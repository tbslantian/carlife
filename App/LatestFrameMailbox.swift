// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoreVideo

/// Coalesces decoded images, never compressed reference frames. At most one
/// main-queue delivery is scheduled for each generation.
final class LatestFrameMailbox {
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var scheduled = false
    private var generation = 0

    func submit(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        latest = pixelBuffer
        guard !scheduled else { lock.unlock(); return }
        scheduled = true
        let run = generation
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.generation == run else { self.lock.unlock(); return }
            let frame = self.latest
            self.latest = nil
            self.scheduled = false
            self.lock.unlock()
            if let frame { self.onFrame?(frame) }
        }
    }

    func clear() {
        lock.lock()
        generation += 1
        latest = nil
        scheduled = false
        lock.unlock()
    }
}
