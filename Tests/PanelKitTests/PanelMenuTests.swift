import AppKit
import XCTest
@testable import PanelKit

@MainActor
final class PanelMenuTests: XCTestCase {
    func testStatusMenuWrapsPluginItemsInStandardBlock() {
        var ran: [String] = []
        let descriptor = PanelDescriptor(id: "Test", title: "Test App", symbol: "bolt")
        // Menu items target the builder weakly; the controller keeps it alive.
        let builder = PanelStatusMenu(
            descriptor: descriptor,
            items: { [.action("刷新") { ran.append("refresh") }, .separator,
                      .action("暂停", isEnabled: false) { ran.append("pause") }] },
            showPanel: { ran.append("show") }
        )
        let menu = builder.make()
        let version = PanelAppInfo.versionLine("Test App")

        XCTAssertEqual(menu.items.map { $0.isSeparatorItem ? "-" : $0.title },
                       ["打开 Test App", "-", "刷新", "-", "暂停", "-", version, "登录时打开", "退出 Test App"])
        XCTAssertFalse(menu.items[4].isEnabled)
        XCTAssertFalse(menu.items[6].isEnabled, "version line is informational")
        XCTAssertEqual(menu.items[8].keyEquivalent, "q")

        for index in [0, 2] {
            let item = menu.items[index]
            _ = (item.target as AnyObject).perform(item.action, with: item)
        }
        XCTAssertEqual(ran, ["show", "refresh"])
    }

    func testStatusMenuWithoutPluginItemsHasNoEmptySection() {
        let descriptor = PanelDescriptor(id: "Test", title: "Test App", symbol: "bolt")
        let menu = PanelStatusMenu(descriptor: descriptor, items: { [] }, showPanel: {}).make()
        XCTAssertEqual(menu.items.map { $0.isSeparatorItem ? "-" : $0.title },
                       ["打开 Test App", "-", PanelAppInfo.versionLine("Test App"), "登录时打开", "退出 Test App"])
    }
}
