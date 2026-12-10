// SPDX-License-Identifier: AGPL-3.0-only

/// How the complete remote image is mapped into the local video viewport.
enum VideoDisplayMode: String, CaseIterable, Identifiable, Sendable {
    /// Preserve all controls while using the entire iPad viewport.
    case fill
    /// Preserve the source aspect ratio and the complete remote image.
    case fit
    /// Preserve the source aspect ratio while clipping edges outside the viewport.
    case crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fill: return "拉伸铺满"
        case .fit: return "完整等比例"
        case .crop: return "裁剪铺满"
        }
    }
}
