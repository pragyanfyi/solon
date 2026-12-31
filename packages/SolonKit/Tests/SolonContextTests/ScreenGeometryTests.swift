import Foundation
import Testing

@testable import SolonContext

struct ScreenGeometryTests {
    /// 1440 × 900 with a 25 pt menu bar and a 75 pt Dock at the bottom.
    private let primary = ScreenGeometry(
        appKitFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        appKitVisibleFrame: CGRect(x: 0, y: 75, width: 1440, height: 800),
        primaryHeight: 900)
    /// Taller, to the right, with its bottom edge 100 pt below the primary one.
    private let second = ScreenGeometry(
        appKitFrame: CGRect(x: 1440, y: -100, width: 1920, height: 1200),
        appKitVisibleFrame: CGRect(x: 1440, y: -100, width: 1920, height: 1175),
        primaryHeight: 900)

    @Test func measuresDownFromTheTopOfThePrimaryScreen() {
        #expect(primary.frame == CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(primary.visibleFrame == CGRect(x: 0, y: 25, width: 1440, height: 800))
        #expect(second.frame == CGRect(x: 1440, y: -200, width: 1920, height: 1200))
        #expect(second.visibleFrame == CGRect(x: 1440, y: -175, width: 1920, height: 1175))
    }

    @Test func picksTheScreenThatShowsMostOfTheWindow() {
        let screens = [primary, second]
        let mostlySecond = CGRect(x: 1300, y: 100, width: 800, height: 600)
        let mostlyPrimary = CGRect(x: 800, y: 100, width: 800, height: 600)
        let nowhere = CGRect(x: -5000, y: 0, width: 100, height: 100)
        #expect(ScreenGeometry.screen(showing: mostlySecond, in: screens) == second)
        #expect(ScreenGeometry.screen(showing: mostlyPrimary, in: screens) == primary)
        #expect(ScreenGeometry.screen(showing: nowhere, in: screens) == primary)
        #expect(ScreenGeometry.screen(showing: nowhere, in: []) == nil)
    }
}
