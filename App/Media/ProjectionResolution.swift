// SPDX-License-Identifier: AGPL-3.0-only
import CoreGraphics

/// Match the projection viewport while keeping the phone's encoding workload
/// bounded. The conservative 16-pixel alignment can cause a tiny ratio change.
struct ProjectionResolution {
    let width: Int32
    let height: Int32

    var label: String { "\(width)×\(height)" }

    static func adaptive(to viewport: CGSize) -> ProjectionResolution {
        guard viewport.width.isFinite, viewport.height.isFinite,
              viewport.width > 0, viewport.height > 0 else {
            return ProjectionResolution(width: 1280, height: 960)
        }
        let scale = 1280 / max(viewport.width, viewport.height)
        func aligned(_ dimension: CGFloat) -> Int32 {
            Int32(min(1280, max(16, (dimension * scale / 16).rounded() * 16)))
        }
        return ProjectionResolution(width: aligned(viewport.width), height: aligned(viewport.height))
    }
}
