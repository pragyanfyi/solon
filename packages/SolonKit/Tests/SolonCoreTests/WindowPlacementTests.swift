import CoreGraphics
import Testing

@testable import SolonCore

struct WindowPlacementTests {
    /// A second screen left of and above the primary one, with an odd size.
    private let area = CGRect(x: -1001, y: -500, width: 1001, height: 701)
    private let window = CGSize(width: 400, height: 300)

    @Test func rawValuesAreTheOnesSavedInRecipes() {
        #expect(
            WindowPlacement.allCases.map(\.rawValue) == [
                "left-half", "right-half", "top-half", "bottom-half", "maximize", "center",
            ])
    }

    @Test func halvesMeetWithoutGapOrOverlap() {
        let left = WindowPlacement.leftHalf.frame(in: area, windowSize: window)
        let right = WindowPlacement.rightHalf.frame(in: area, windowSize: window)
        #expect(left == CGRect(x: -1001, y: -500, width: 500, height: 701))
        #expect(right == CGRect(x: -501, y: -500, width: 501, height: 701))

        let top = WindowPlacement.topHalf.frame(in: area, windowSize: window)
        let bottom = WindowPlacement.bottomHalf.frame(in: area, windowSize: window)
        #expect(top == CGRect(x: -1001, y: -500, width: 1001, height: 350))
        #expect(bottom == CGRect(x: -1001, y: -150, width: 1001, height: 351))
    }

    @Test func maximizeFillsTheArea() {
        #expect(WindowPlacement.maximize.frame(in: area, windowSize: window) == area)
    }

    @Test func centerKeepsTheSizeUnlessItDoesNotFit() {
        #expect(
            WindowPlacement.center.frame(in: area, windowSize: window)
                == CGRect(x: -701, y: -300, width: 400, height: 300))
        #expect(
            WindowPlacement.center.frame(in: area, windowSize: CGSize(width: 5000, height: 5000))
                == area)
    }

    @Test func aWindowThatStaysTooLargeIsKeptOnTheScreen() {
        let size = CGSize(width: 700, height: 600)
        #expect(
            WindowPlacement.rightHalf.origin(for: size, in: area) == CGPoint(x: -700, y: -500))
        #expect(
            WindowPlacement.bottomHalf.origin(for: size, in: area) == CGPoint(x: -1001, y: -399))
        // Larger than the screen: the top left, with the title bar, stays visible.
        let huge = CGSize(width: 2000, height: 2000)
        #expect(WindowPlacement.rightHalf.origin(for: huge, in: area) == area.origin)
    }
}
