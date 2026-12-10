// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import CoreVideo

enum RemoteTouchPhase: Sendable {
    case down, move, up, cancel
}

/// Pixel coordinates in the negotiated remote logical display (not UIKit points).
struct RemoteTouchEvent: Sendable {
    let phase: RemoteTouchPhase
    let x: Int32
    let y: Int32
}

/// A single-pointer input surface that inversely maps the selected video
/// transform. Touches in fit-mode bars never begin a remote gesture; an active
/// drag can leave the picture and remains clamped until release.
@MainActor
final class RemoteTouchContainerView: UIView {
    var onTouch: ((RemoteTouchEvent) -> Void)?
    var onViewportChanged: ((CGSize) -> Void)?
    var remoteInputEnabled = true {
        didSet {
            if !remoteInputEnabled { releaseTouch() }
            isUserInteractionEnabled = remoteInputEnabled
        }
    }
    var streamSize = CGSize(width: 1920, height: 1080) {
        didSet { if oldValue != streamSize { releaseTouch() } }
    }
    let videoView = H264VideoView(frame: .zero)
    var displayMode: VideoDisplayMode {
        get { videoView.displayMode }
        set {
            guard newValue != videoView.displayMode else { return }
            releaseTouch()
            videoView.displayMode = newValue
        }
    }

    private var trackedTouch: UITouch?
    private var lastPoint: (x: Int32, y: Int32)?
    private var previousBounds: CGRect = .zero
    private var previousViewportSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        backgroundColor = .black
        isMultipleTouchEnabled = false
        isExclusiveTouch = true
        clipsToBounds = true
        addSubview(videoView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != previousBounds { releaseTouch(); previousBounds = bounds }
        videoView.frame = bounds
        let size = bounds.size
        if size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
           size != previousViewportSize {
            previousViewportSize = size
            onViewportChanged?(size)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { releaseTouch() }
    }

    func display(_ pixelBuffer: CVPixelBuffer) {
        let nextSize = CGSize(width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)), height: CGFloat(CVPixelBufferGetHeight(pixelBuffer)))
        if nextSize != videoView.imageSize { releaseTouch() }
        videoView.display(pixelBuffer)
    }

    func reset() {
        releaseTouch()
        videoView.reset()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard remoteInputEnabled, trackedTouch == nil, let touch = touches.first,
              let point = map(touch.location(in: self), mustBeInside: true) else { return }
        trackedTouch = touch
        lastPoint = point
        onTouch?(RemoteTouchEvent(phase: .down, x: point.x, y: point.y))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(where: { $0 === touch }),
              let point = map(touch.location(in: self), mustBeInside: false) else { return }
        guard lastPoint?.x != point.x || lastPoint?.y != point.y else { return }
        lastPoint = point
        onTouch?(RemoteTouchEvent(phase: .move, x: point.x, y: point.y))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(where: { $0 === touch }) else { return }
        let point = map(touch.location(in: self), mustBeInside: false) ?? lastPoint
        trackedTouch = nil
        lastPoint = nil
        if let point { onTouch?(RemoteTouchEvent(phase: .up, x: point.x, y: point.y)) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = trackedTouch, touches.contains(where: { $0 === touch }) else { return }
        releaseTouch()
    }

    private func releaseTouch() {
        trackedTouch = nil
        guard let point = lastPoint else { return }
        lastPoint = nil
        onTouch?(RemoteTouchEvent(phase: .cancel, x: point.x, y: point.y))
    }

    private func map(_ point: CGPoint, mustBeInside: Bool) -> (x: Int32, y: Int32)? {
        let rect = videoView.convert(videoView.videoContentRect, to: self)
        let width = streamSize.width.rounded(.down)
        let height = streamSize.height.rounded(.down)
        guard rect.width > 0, rect.height > 0, width.isFinite, height.isFinite,
              width >= 1, height >= 1, width <= CGFloat(Int32.max), height <= CGFloat(Int32.max),
              point.x.isFinite, point.y.isFinite else { return nil }
        guard !mustBeInside || (bounds.contains(point) && rect.contains(point)) else { return nil }
        let normalizedX = min(1, max(0, (point.x - rect.minX) / rect.width))
        let normalizedY = min(1, max(0, (point.y - rect.minY) / rect.height))
        return (Int32((normalizedX * (width - 1)).rounded()),
                Int32((normalizedY * (height - 1)).rounded()))
    }
}
