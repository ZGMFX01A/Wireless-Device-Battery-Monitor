import CoreGraphics

enum PanelPlacement {
    static let preferredSize = CGSize(width: 394, height: 540)

    static func frame(anchoredTo anchor: CGRect, visibleFrame: CGRect) -> CGRect {
        let safe = visibleFrame.insetBy(dx: 6, dy: 6)
        let width = min(preferredSize.width, safe.width)
        let top = min(anchor.minY - 5, safe.maxY)
        let height = min(preferredSize.height, max(0, top - safe.minY))
        let x = min(max(anchor.maxX - width, safe.minX), safe.maxX - width)
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}
