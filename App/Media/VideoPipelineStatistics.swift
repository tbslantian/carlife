// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A decoder-local snapshot. Rates and latency samples cover the last reporting
/// window; error, recovery and drop counts are cumulative for this decoder.
/// Decoded output is not proof that a frame was presented on the iPad display.
struct VideoPipelineStatistics: Sendable {
    var inputFPS: Double = 0
    var decodedFPS: Double = 0
    var decodeP50Milliseconds: Double = 0
    var decodeP90Milliseconds: Double = 0
    var queuedFrames: Int = 0
    var queuedBytes: Int = 0
    var inFlightFrames: Int = 0
    var maxQueueWaitMilliseconds: Double = 0
    var recoveries: Int = 0
    var droppedFrames: Int = 0
    var decodeErrors: Int = 0
}
