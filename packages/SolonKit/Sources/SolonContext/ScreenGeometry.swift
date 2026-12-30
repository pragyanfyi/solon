import AppKit

/// A screen in Accessibility coordinates.
///
/// AppKit measures y upwards from the bottom of the primary screen. Accessibility measures it
/// downwards from the top of that same screen, whichever screen a window is on.
struct ScreenGeometry: Sendable, Equatable {
    var frame: CGRect
    /// The frame without the menu bar and the Dock.
    var visibleFrame: CGRect

    /// - Parameter primaryHeight: The height of the screen whose AppKit origin is (0, 0).
    init(appKitFrame: CGRect, appKitVisibleFrame: CGRect, primaryHeight: CGFloat) {
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(
                x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        }
        frame = flipped(appKitFrame)
        visibleFrame = flipped(appKitVisibleFrame)
    }

    /// Every screen, the primary one first.
    @MainActor
    static func current() -> [ScreenGeometry] {
        let screens = NSScreen.screens
        // Not `NSScreen.main`, which is the screen with keyboard focus.
        guard let primary = screens.first else { return [] }
        return screens.map {
            ScreenGeometry(
                appKitFrame: $0.frame, appKitVisibleFrame: $0.visibleFrame,
                primaryHeight: primary.frame.height)
        }
    }

    /// The screen that shows most of `window`, or the primary screen if none shows any of it.
    static func screen(showing window: CGRect, in screens: [ScreenGeometry]) -> ScreenGeometry? {
        func visibleArea(_ screen: ScreenGeometry) -> CGFloat {
            let overlap = screen.frame.intersection(window)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = screens.max(by: { visibleArea($0) < visibleArea($1) }) else { return nil }
        return visibleArea(best) > 0 ? best : screens.first
    }
}
