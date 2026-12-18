import CoreGraphics

/// Pure placement math, kept separate so it can be unit tested.
enum PanelLayout {
    static let margin: CGFloat = 6

    /// Height available below the status item inside the visible screen area.
    static func availableHeight(anchor: CGRect, visible: CGRect, limit: CGFloat) -> CGFloat {
        let top = min(anchor.minY, visible.maxY) - margin
        return max(0, min(limit, top - visible.minY - margin))
    }

    /// Centered under the status item, hanging from the menu bar, kept on screen.
    static func frame(anchor: CGRect, visible: CGRect, size: CGSize) -> CGRect {
        let top = min(anchor.minY, visible.maxY) - margin
        let width = min(size.width, visible.width - margin * 2)
        let height = min(size.height, max(0, top - visible.minY - margin))
        let x = max(visible.minX + margin, min(anchor.midX - width / 2, visible.maxX - width - margin))
        return CGRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height.rounded())
    }
}
