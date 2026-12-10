// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

/// Decodes complete Annex B access units on a private serial queue.
/// Callbacks run on that queue, not on the main thread. The UI should coalesce
/// decoded pixel buffers before displaying them; compressed P-frames cannot be
/// dropped independently without losing their reference chain.
final class H264Decoder {
    var onFrame: ((CVPixelBuffer) -> Void)? {
        get { callbackLock.lock(); defer { callbackLock.unlock() }; return frameCallback }
        set { callbackLock.lock(); frameCallback = newValue; callbackLock.unlock() }
    }
    var onNeedsKeyframe: ((String) -> Void)? {
        get { callbackLock.lock(); defer { callbackLock.unlock() }; return keyframeCallback }
        set { callbackLock.lock(); keyframeCallback = newValue; callbackLock.unlock() }
    }
    var onFormat: ((Int, Int) -> Void)? {
        get { callbackLock.lock(); defer { callbackLock.unlock() }; return formatCallback }
        set { callbackLock.lock(); formatCallback = newValue; callbackLock.unlock() }
    }
    var onStatistics: ((VideoPipelineStatistics) -> Void)? {
        get { callbackLock.lock(); defer { callbackLock.unlock() }; return statisticsCallback }
        set { callbackLock.lock(); statisticsCallback = newValue; callbackLock.unlock() }
    }

    private let callbackLock = NSLock()
    private var frameCallback: ((CVPixelBuffer) -> Void)?
    private var keyframeCallback: ((String) -> Void)?
    private var formatCallback: ((Int, Int) -> Void)?
    private var statisticsCallback: ((VideoPipelineStatistics) -> Void)?

    private final class OutputContext {
        weak var owner: H264Decoder?
        let generation: UInt64

        init(owner: H264Decoder, generation: UInt64) {
            self.owner = owner
            self.generation = generation
        }
    }

    /// Kept alive by pendingFrames until the native callback has returned, or
    /// until native teardown has drained every callback for its generation.
    private final class FrameContext {
        let identifier: UInt64
        let submittedAt: Double

        init(identifier: UInt64, submittedAt: Double) {
            self.identifier = identifier
            self.submittedAt = submittedAt
        }
    }

    /// Adapted from DiPlay's VideoBacklogRecovery policy. A delayed burst or a
    /// static final frame is allowed to drain; only a sustained growing backlog
    /// or a very old active queue asks for a fresh compressed reference chain.
    private struct BacklogRecovery {
        var episodeStart: Double?
        var initialSpan: Double = 0
        var initialPendingFrames = 0

        mutating func reset() {
            episodeStart = nil
            initialSpan = 0
            initialPendingFrames = 0
        }

        mutating func observe(now: Double, receivedAt: Double, pendingFrames: Int,
                              newestReceivedAt: Double) -> Bool {
            guard pendingFrames > 0, now >= newestReceivedAt,
                  newestReceivedAt >= receivedAt else {
                reset()
                return false
            }
            let age = now - receivedAt
            let span = newestReceivedAt - receivedAt
            if age <= 0.150 || span <= 0.050 {
                reset()
                return false
            }
            if age >= 1.500 && span >= 0.100 {
                reset()
                return true
            }
            guard age > 0.250, span >= 0.100 else { return false }
            guard let start = episodeStart else {
                episodeStart = now
                initialSpan = span
                initialPendingFrames = pendingFrames
                return false
            }
            let growing = span - initialSpan >= 0.100 ||
                pendingFrames - initialPendingFrames >= 4
            guard now - start >= 0.750, growing else { return false }
            reset()
            return true
        }
    }

    private let queue = DispatchQueue(label: "CarLifeReceiver.H264Decoder", qos: .userInteractive)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let admissionLock = NSLock()
    private var queuedBytes = 0
    private var queuedFrames = 0
    private var recoveryQueued = false
    private var acceptsInput = true
    private var inputFrames = 0
    private var rejectedFrames = 0
    private var inputSequence: UInt64 = 0
    private var newestReceivedAt: Double = 0
    private let maximumQueuedBytes = 16 * 1024 * 1024
    private let maximumQueuedFrames = 30
    private let maximumInFlightFrames = 12

    // Access only from queue, including delivery of VideoToolbox callbacks.
    private var session: VTDecompressionSession?
    private var contextPointer: UnsafeMutableRawPointer?
    private var format: CMVideoFormatDescription?
    private var sps: Data?
    private var pps: Data?
    private var waitingForIDR = true
    private var invalidated = false
    private var generation: UInt64 = 0
    private var inFlightFrames = 0
    private var lastKeyframeRequest = -Double.infinity
    private var timestampEpoch: UInt64 = 0
    private var previousTimestamp: UInt32?
    private var statisticsTimer: DispatchSourceTimer?
    private var statisticsWindowStarted = ProcessInfo.processInfo.systemUptime
    private var previousInputFrames = 0
    private var decodedFramesInWindow = 0
    private var decodeLatencies: [Double] = []
    private var maxQueueWaitMilliseconds: Double = 0
    private var recoveries = 0
    private var discardedFrames = 0
    private var decodeErrors = 0
    private var nextFrameIdentifier: UInt64 = 0
    private var pendingFrames: [UInt64: FrameContext] = [:]
    private var discardThroughSequence: UInt64 = 0
    private var backlogRecovery = BacklogRecovery()
    private let maximumLatencySamples = 512

    init() {
        queue.setSpecific(key: queueKey, value: true)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.publishStatistics() }
        statisticsTimer = timer
        timer.resume()
    }

    deinit {
        statisticsTimer?.cancel()
        if DispatchQueue.getSpecific(key: queueKey) == true {
            destroySession()
        } else {
            queue.sync { destroySession() }
        }
    }

    func decode(_ accessUnit: Data, timestampMilliseconds: UInt32) {
        guard !accessUnit.isEmpty else { return }
        admissionLock.lock()
        guard acceptsInput else { admissionLock.unlock(); return }
        // Capture after admission is serialized, so receive times preserve the
        // same order as the queue even if callers arrive on different threads.
        let receivedAt = ProcessInfo.processInfo.systemUptime
        inputFrames += 1
        if accessUnit.count > AnnexBAccessUnit.maximumBytes || queuedFrames >= maximumQueuedFrames ||
            queuedBytes > maximumQueuedBytes - accessUnit.count {
            rejectedFrames += 1
            // The lost compressed access unit creates a discontinuity. Reset at
            // this precise place in queue order and require a fresh IDR.
            if !recoveryQueued {
                recoveryQueued = true
                queue.async { [weak self] in
                    guard let self else { return }
                    self.recover("Video input exceeded the decoder queue limit.")
                    self.admissionLock.lock()
                    self.recoveryQueued = false
                    self.admissionLock.unlock()
                }
            }
            admissionLock.unlock()
            return
        }
        queuedFrames += 1
        queuedBytes += accessUnit.count
        inputSequence &+= 1
        let sequence = inputSequence
        newestReceivedAt = receivedAt
        queue.async { [weak self] in
            guard let self else { return }
            self.admissionLock.lock()
            self.queuedFrames -= 1
            self.queuedBytes -= accessUnit.count
            let pending = self.queuedFrames
            let newest = self.newestReceivedAt
            let lastAdmittedSequence = self.inputSequence
            self.admissionLock.unlock()
            guard !self.invalidated else { return }
            guard sequence > self.discardThroughSequence else {
                self.discardedFrames += 1
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            self.maxQueueWaitMilliseconds = max(self.maxQueueWaitMilliseconds,
                                                max(0, now - receivedAt) * 1000)
            if self.backlogRecovery.observe(now: now, receivedAt: receivedAt,
                                            pendingFrames: pending, newestReceivedAt: newest) {
                // GCD blocks cannot be removed. Reject all already-admitted
                // units through this cutoff, then wait for a new IDR. Never
                // keep a P-frame whose earlier reference frame was discarded.
                self.discardThroughSequence = lastAdmittedSequence
                self.discardedFrames += 1
                self.recover("Video input remained behind a growing live stream.")
                return
            }
            self.decodeOnQueue(accessUnit, timestamp: timestampMilliseconds)
        }
        admissionLock.unlock()
    }

    /// Reusable reset, for a stream discontinuity or an app foreground transition.
    /// Work already submitted is drained before this reset; callers that start a
    /// different connection should use a new H264Decoder to isolate callbacks.
    func reset() {
        queue.async { [self] in
            guard !self.invalidated else { return }
            self.destroySession()
            self.sps = nil
            self.pps = nil
            self.waitingForIDR = true
            self.timestampEpoch = 0
            self.previousTimestamp = nil
            self.lastKeyframeRequest = -Double.infinity
            self.backlogRecovery.reset()
            self.publishStatistics(force: true)
        }
    }

    /// Permanently stops this instance. Pending callbacks from the old session
    /// are rejected by their generation before any client callback is delivered.
    func invalidate() {
        admissionLock.lock()
        acceptsInput = false
        admissionLock.unlock()
        // Retain through native teardown, even if the caller immediately
        // releases its last reference to this decoder after invalidate().
        queue.async { [self] in
            self.invalidated = true
            self.destroySession()
            self.sps = nil
            self.pps = nil
            self.backlogRecovery.reset()
            self.publishStatistics(force: true)
            self.statisticsTimer?.cancel()
        }
    }

    private func decodeOnQueue(_ bytes: Data, timestamp: UInt32) {
        let accessUnit: AnnexBAccessUnit
        do {
            accessUnit = try AnnexBAccessUnit(data: bytes)
        } catch {
            decodeErrors += 1
            discardedFrames += 1
            recover(error.localizedDescription)
            return
        }

        var parametersChanged = false
        for unit in accessUnit.units {
            if unit.type == 7, sps != unit.bytes { sps = unit.bytes; parametersChanged = true }
            if unit.type == 8, pps != unit.bytes { pps = unit.bytes; parametersChanged = true }
        }
        if parametersChanged { destroySession(); waitingForIDR = true }
        guard accessUnit.containsPicture else { return }
        guard let sps, let pps else {
            discardedFrames += 1
            requestKeyframe("Waiting for H.264 SPS/PPS.")
            return
        }
        if waitingForIDR, !accessUnit.containsIDR {
            discardedFrames += 1
            requestKeyframe("Waiting for a complete H.264 keyframe.")
            return
        }
        if inFlightFrames >= maximumInFlightFrames {
            if !accessUnit.containsIDR { discardedFrames += 1 }
            recover("Hardware decoder fell behind the incoming video stream.")
            guard accessUnit.containsIDR else { return }
        }
        if session == nil {
            guard createSession(sps: sps, pps: pps) else { return }
        }
        guard let session, let format else { return }
        let payload = accessUnit.pictureSampleData()
        guard let sample = makeSample(payload, format: format, timestamp: timestamp) else {
            decodeErrors += 1
            discardedFrames += 1
            recover("Unable to allocate a compressed video sample.")
            return
        }
        waitingForIDR = false
        nextFrameIdentifier &+= 1
        let frameContext = FrameContext(identifier: nextFrameIdentifier,
                                        submittedAt: ProcessInfo.processInfo.systemUptime)
        pendingFrames[frameContext.identifier] = frameContext
        inFlightFrames += 1
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample,
            flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback],
            frameRefcon: Unmanaged.passUnretained(frameContext).toOpaque(), infoFlagsOut: nil)
        if status != noErr {
            decodeErrors += 1
            // Invalidate the generation even when VideoToolbox has already
            // queued an output callback for the rejected sample.
            recover("VideoToolbox rejected a video sample (\(status)).")
        }
    }

    private func createSession(sps: Data, pps: Data) -> Bool {
        var description: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsBytes -> OSStatus in
            pps.withUnsafeBytes { ppsBytes -> OSStatus in
                guard let first = spsBytes.bindMemory(to: UInt8.self).baseAddress,
                      let second = ppsBytes.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                let pointers: [UnsafePointer<UInt8>] = [first, second]
                let sizes = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { pointerBuffer in
                    sizes.withUnsafeBufferPointer { sizeBuffer in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault, parameterSetCount: 2,
                            parameterSetPointers: pointerBuffer.baseAddress!,
                            parameterSetSizes: sizeBuffer.baseAddress!, nalUnitHeaderLength: 4,
                            formatDescriptionOut: &description)
                    }
                }
            }
        }
        guard status == noErr, let description else {
            decodeErrors += 1
            discardedFrames += 1
            requestKeyframe("Invalid H.264 parameter sets (\(status)).")
            publishStatistics(force: true)
            return false
        }

        generation &+= 1
        let context = OutputContext(owner: self, generation: generation)
        let pointer = Unmanaged.passRetained(context).toOpaque()
        var record = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { reference, frameReference, status, flags, image, _, _ in
                guard let reference else { return }
                let context = Unmanaged<OutputContext>.fromOpaque(reference).takeUnretainedValue()
                guard let owner = context.owner else { return }
                let outputGeneration = context.generation
                let callbackArrivedAt = ProcessInfo.processInfo.systemUptime
                // Copy immutable timing while pendingFrames still owns this
                // context. Teardown waits for this native callback to finish.
                let frameContext = frameReference.map {
                    Unmanaged<FrameContext>.fromOpaque($0).takeUnretainedValue()
                }
                // Never synchronously wait for the decoder queue here: session
                // invalidation on it waits for these native callbacks to return.
                // Keep the temporary strong owner alive until a queue block
                // executes. Otherwise its last release could run deinit on this
                // native callback thread and wait for the callback itself.
                owner.queue.async { [owner] in
                    owner.receiveOutput(status: status, flags: flags, image: image,
                                        outputGeneration: outputGeneration,
                                        frameContext: frameContext,
                                        callbackArrivedAt: callbackArrivedAt)
                }
            }, decompressionOutputRefCon: pointer)
        var specification: [CFString: Any] = [:]
        if #available(iOS 17.0, *) {
            specification[kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder] = true
        }
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        var created: VTDecompressionSession?
        let creationStatus = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault,
            formatDescription: description,
            decoderSpecification: specification.isEmpty ? nil : specification as CFDictionary,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: &record, decompressionSessionOut: &created)
        guard creationStatus == noErr, let created else {
            Unmanaged<OutputContext>.fromOpaque(pointer).release()
            decodeErrors += 1
            discardedFrames += 1
            requestKeyframe("Unable to create the H.264 decoder (\(creationStatus)).")
            publishStatistics(force: true)
            return false
        }
        session = created
        contextPointer = pointer
        format = description
        VTSessionSetProperty(created, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        onFormat?(Int(dimensions.width), Int(dimensions.height))
        return true
    }

    private func makeSample(_ payload: Data, format: CMVideoFormatDescription,
                            timestamp: UInt32) -> CMSampleBuffer? {
        guard !payload.isEmpty else { return nil }
        var block: CMBlockBuffer?
        let allocationStatus = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault,
            memoryBlock: nil, blockLength: payload.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: payload.count,
            flags: 0, blockBufferOut: &block)
        guard allocationStatus == kCMBlockBufferNoErr, let block else { return nil }
        let copyStatus = payload.withUnsafeBytes { raw -> OSStatus in
            guard let baseAddress = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: baseAddress, blockBuffer: block,
                offsetIntoDestination: 0, dataLength: payload.count)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }
        if let previousTimestamp, timestamp < previousTimestamp,
           previousTimestamp - timestamp > UInt32.max / 2 {
            timestampEpoch += UInt64(UInt32.max) + 1
        }
        previousTimestamp = timestamp
        let milliseconds = timestampEpoch + UInt64(timestamp)
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMTime(value: Int64(milliseconds), timescale: 1000),
            decodeTimeStamp: .invalid)
        var size = payload.count
        var sample: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault,
            dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        return sampleStatus == noErr ? sample : nil
    }

    private func receiveOutput(status: OSStatus, flags: VTDecodeInfoFlags,
                               image: CVImageBuffer?, outputGeneration: UInt64,
                               frameContext: FrameContext?, callbackArrivedAt: Double) {
        guard outputGeneration == generation, !invalidated else { return }
        guard let frameContext else {
            decodeErrors += 1
            recover("VideoToolbox returned a frame without its decoding context.")
            return
        }
        guard pendingFrames.removeValue(forKey: frameContext.identifier) != nil else { return }
        inFlightFrames = pendingFrames.count
        if decodeLatencies.count < maximumLatencySamples {
            decodeLatencies.append(max(0, callbackArrivedAt - frameContext.submittedAt) * 1000)
        }
        guard status == noErr else {
            decodeErrors += 1
            discardedFrames += 1
            recover("VideoToolbox could not decode a frame (\(status)).")
            return
        }
        // kVTDecodeInfo_FrameDropped = 1 << 1. Use the header-defined bit to
        // avoid Swift SDK importer differences (.frameDropped / ._FrameDropped).
        guard flags.rawValue & UInt32(1 << 1) == 0, let image else {
            discardedFrames += 1
            return
        }
        decodedFramesInWindow += 1
        onFrame?(image)
    }

    private func publishStatistics(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - statisticsWindowStarted
        guard force || elapsed >= 1 else { return }
        admissionLock.lock()
        let received = inputFrames
        let rejected = rejectedFrames
        let pendingCount = queuedFrames
        let pendingBytes = queuedBytes
        admissionLock.unlock()
        let sortedLatencies = decodeLatencies.sorted()
        func percentile(_ fraction: Double) -> Double {
            guard !sortedLatencies.isEmpty else { return 0 }
            return sortedLatencies[Int(Double(sortedLatencies.count - 1) * fraction)]
        }
        var statistics = VideoPipelineStatistics()
        if elapsed > 0 {
            statistics.inputFPS = Double(received - previousInputFrames) / elapsed
            statistics.decodedFPS = Double(decodedFramesInWindow) / elapsed
        }
        statistics.decodeP50Milliseconds = percentile(0.5)
        statistics.decodeP90Milliseconds = percentile(0.9)
        statistics.queuedFrames = pendingCount
        statistics.queuedBytes = pendingBytes
        statistics.inFlightFrames = inFlightFrames
        statistics.maxQueueWaitMilliseconds = maxQueueWaitMilliseconds
        statistics.recoveries = recoveries
        statistics.droppedFrames = discardedFrames + rejected
        statistics.decodeErrors = decodeErrors
        statisticsWindowStarted = now
        previousInputFrames = received
        decodedFramesInWindow = 0
        decodeLatencies.removeAll(keepingCapacity: true)
        maxQueueWaitMilliseconds = 0
        onStatistics?(statistics)
    }

    private func requestKeyframe(_ reason: String) {
        waitingForIDR = true
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastKeyframeRequest >= 1 else { return }
        lastKeyframeRequest = now
        onNeedsKeyframe?(reason)
    }

    private func recover(_ reason: String) {
        guard !invalidated else { return }
        recoveries += 1
        backlogRecovery.reset()
        destroySession()
        requestKeyframe(reason)
        publishStatistics(force: true)
    }

    private func destroySession() {
        generation &+= 1
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        format = nil
        // Native callbacks are drained above before releasing frame refcons.
        discardedFrames += pendingFrames.count
        pendingFrames.removeAll(keepingCapacity: true)
        inFlightFrames = 0
        if let contextPointer {
            Unmanaged<OutputContext>.fromOpaque(contextPointer).release()
        }
        contextPointer = nil
    }
}
