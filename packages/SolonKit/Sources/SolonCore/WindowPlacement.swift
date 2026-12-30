import CoreGraphics

/// Where a window can go on its screen. The raw values are saved in recipes.
public enum WindowPlacement: String, Sendable, CaseIterable {
    case leftHalf = "left-half"
    case rightHalf = "right-half"
    case topHalf = "top-half"
    case bottomHalf = "bottom-half"
    case maximize
    case center

    /// The frame for a window, in coordinates where y grows downwards, as Accessibility uses.
    ///
    /// - Parameters:
    ///   - area: The part of the screen that windows may cover.
    ///   - windowSize: The current size, which only `center` keeps.
    public func frame(in area: CGRect, windowSize: CGSize) -> CGRect {
        // Whole points, with the odd one going to the second half, so that two halves meet
        // without a gap or an overlap.
        let halfWidth = (area.width / 2).rounded(.down)
        let halfHeight = (area.height / 2).rounded(.down)
        switch self {
        case .leftHalf:
            return CGRect(x: area.minX, y: area.minY, width: halfWidth, height: area.height)
        case .rightHalf:
            return CGRect(
                x: area.minX + halfWidth, y: area.minY,
                width: area.width - halfWidth, height: area.height)
        case .topHalf:
            return CGRect(x: area.minX, y: area.minY, width: area.width, height: halfHeight)
        case .bottomHalf:
            return CGRect(
                x: area.minX, y: area.minY + halfHeight,
                width: area.width, height: area.height - halfHeight)
        case .maximize:
            return area
        case .center:
            let width = min(windowSize.width, area.width)
            let height = min(windowSize.height, area.height)
            return CGRect(
                x: area.minX + ((area.width - width) / 2).rounded(.down),
                y: area.minY + ((area.height - height) / 2).rounded(.down),
                width: width, height: height)
        }
    }

    /// Where to put a window that did not take the size of `frame(in:windowSize:)`, because
    /// many windows have a minimum or fixed size. Keeps it from hanging over the edge.
    public func origin(for size: CGSize, in area: CGRect) -> CGPoint {
        let target = frame(in: area, windowSize: size).origin
        return CGPoint(
            x: max(area.minX, min(target.x, area.maxX - size.width)),
            y: max(area.minY, min(target.y, area.maxY - size.height)))
    }
}
