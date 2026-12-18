import XCTest
@testable import PanelKit

final class PanelLayoutTests: XCTestCase {
    // 1512×982 screen with a 37pt menu bar; visible area excludes the menu bar.
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 945)

    func testCentersUnderStatusItem() {
        let anchor = CGRect(x: 1000, y: 945, width: 30, height: 37)
        let frame = PanelLayout.frame(anchor: anchor, visible: visible, size: CGSize(width: 360, height: 400))
        XCTAssertEqual(frame.midX, anchor.midX, accuracy: 1)
        XCTAssertEqual(frame.maxY, 945 - PanelLayout.margin)
        XCTAssertEqual(frame.height, 400)
    }

    func testClampsToRightEdge() {
        let anchor = CGRect(x: 1490, y: 945, width: 22, height: 37)
        let frame = PanelLayout.frame(anchor: anchor, visible: visible, size: CGSize(width: 360, height: 400))
        XCTAssertEqual(frame.maxX, visible.maxX - PanelLayout.margin)
    }

    func testClampsToLeftEdgeOfSecondaryScreen() {
        let secondary = CGRect(x: -1920, y: 0, width: 1920, height: 1050)
        let anchor = CGRect(x: -1915, y: 1050, width: 22, height: 30)
        let frame = PanelLayout.frame(anchor: anchor, visible: secondary, size: CGSize(width: 400, height: 300))
        XCTAssertEqual(frame.minX, secondary.minX + PanelLayout.margin)
    }

    func testHeightLimitedByScreenAndDescriptor() {
        let anchor = CGRect(x: 700, y: 945, width: 30, height: 37)
        XCTAssertEqual(PanelLayout.availableHeight(anchor: anchor, visible: visible, limit: 560), 560)
        let short = CGRect(x: 0, y: 0, width: 1512, height: 400)
        let low = CGRect(x: 700, y: 400, width: 30, height: 37)
        XCTAssertEqual(PanelLayout.availableHeight(anchor: low, visible: short, limit: 560), 400 - PanelLayout.margin * 2)
        let frame = PanelLayout.frame(anchor: low, visible: short, size: CGSize(width: 360, height: 900))
        XCTAssertGreaterThanOrEqual(frame.minY, short.minY + PanelLayout.margin)
    }
}

final class PanelCommandTests: XCTestCase {
    func testMatchesFirstDeclaredFlagAndIgnoresExecutable() {
        let probe = PanelCommand("--probe") { _ in }
        let list = PanelCommand("--list") { _ in }
        XCTAssertEqual(PanelCommand.match([probe, list], in: ["/app", "--list", "--probe"])?.flag, "--probe")
        XCTAssertNil(PanelCommand.match([probe], in: ["--probe"]))
        XCTAssertNil(PanelCommand.match([probe], in: ["/app", "--show"]))
        XCTAssertEqual(PanelApp.requestedShowPanelID(in: ["/app", "--show=GooglePanel"]), "GooglePanel")
        XCTAssertNil(PanelApp.requestedShowPanelID(in: ["/app", "--show"]))
    }
}
