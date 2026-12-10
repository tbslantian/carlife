// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import AVFoundation
import CoreMedia
import CoreVideo

/// Displays already decoded images. Keeping only the most recent unrendered
/// image is safe here because H.264 reference decoding has already completed.
@MainActor
final class H264VideoView: UIView {
    /// Counts submission to AVSampleBufferDisplayLayer, not physical screen refreshes.
    var onSubmittedFrame: (() -> Void)?
    var onReplacedFrame: (() -> Void)?
    var onDisplayFailure: ((String) -> Void)?
    private let sampleLayer = AVSampleBufferDisplayLayer()
    private var format: CMVideoFormatDescription?
    private var formatPixelType: OSType?
    private var pendingSample: CMSampleBuffer?
    private var retryScheduled = false
    private var generation: UInt64 = 0
    private var reportedFailure = false
    private(set) var imageSize: CGSize = .zero
    var displayMode: VideoDisplayMode = .fill {
        didSet {
            guard oldValue != displayMode else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            updateVideoGravity()
            CATransaction.commit()
        }
    }

    /// The transformed source-image rectangle, including offscreen edges in
    /// crop mode. Input uses its inverse transform rather than viewport ratios.
    var videoContentRect: CGRect {
        guard imageSize.width.isFinite, imageSize.height.isFinite,
              imageSize.width > 0, imageSize.height > 0,
              bounds.width.isFinite, bounds.height.isFinite, !bounds.isEmpty else { return .zero }
        switch displayMode {
        case .fill:
            return bounds
        case .fit:
            return AVMakeRect(aspectRatio: imageSize, insideRect: bounds)
        case .crop:
            let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        updateVideoGravity()
        sampleLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(sampleLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        isOpaque = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        updateVideoGravity()
        sampleLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(sampleLayer)
    }

    private func updateVideoGravity() {
        switch displayMode {
        case .fill: sampleLayer.videoGravity = .resize
        case .fit: sampleLayer.videoGravity = .resizeAspect
        case .crop: sampleLayer.videoGravity = .resizeAspectFill
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sampleLayer.frame = bounds
        CATransaction.commit()
    }

    func display(_ pixelBuffer: CVPixelBuffer) {
        let nextSize = CGSize(width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)), height: CGFloat(CVPixelBufferGetHeight(pixelBuffer)))
        let pixelType = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if nextSize != imageSize || pixelType != formatPixelType || format == nil {
            sampleLayer.flush()
            pendingSample = nil
            imageSize = nextSize
            formatPixelType = pixelType
            var created: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer, formatDescriptionOut: &created)
            guard status == noErr, let created else { format = nil; return }
            format = created
        }
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample)
        guard status == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if pendingSample != nil { onReplacedFrame?() }
        pendingSample = sample
        drainLatestFrame()
    }

    func reset() {
        generation &+= 1
        retryScheduled = false
        pendingSample = nil
        format = nil
        formatPixelType = nil
        imageSize = .zero
        reportedFailure = false
        sampleLayer.flushAndRemoveImage()
    }

    private func drainLatestFrame() {
        guard let sample = pendingSample else { return }
        if sampleLayer.status == .failed || sampleLayer.requiresFlushToResumeDecoding {
            if !reportedFailure {
                reportedFailure = true
                // Report a numeric code only; framework error messages may carry context.
                let code = (sampleLayer.error as NSError?)?.code ?? 0
                onDisplayFailure?("显示层重置（错误码 \(code)）")
            }
            sampleLayer.flush()
        }
        if sampleLayer.isReadyForMoreMediaData {
            pendingSample = nil
            sampleLayer.enqueue(sample)
            if sampleLayer.status != .failed { reportedFailure = false }
            onSubmittedFrame?()
        } else if !retryScheduled {
            retryScheduled = true
            let scheduledGeneration = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
                guard let self, self.generation == scheduledGeneration else { return }
                self.retryScheduled = false
                self.drainLatestFrame()
            }
        }
    }
}
