import AppKit
import SwiftUI
import XCTest
@testable import PanelKit

@MainActor
private final class GrowingPlugin: PanelPlugin {
    final class Model: ObservableObject { @Published var rows = 3 }
    let model = Model()
    var refreshes = 0
    let descriptor = PanelDescriptor(id: "PanelKitTest", title: "Test", symbol: "square", maxHeight: 500,
                                     refresh: .onShow)

    func makePanel(context: PanelContext) -> some View { GrowingView(model: model) }
    func refresh(context: PanelContext) async { refreshes += 1 }

    struct GrowingView: View {
        @ObservedObject var model: Model
        var body: some View {
            PanelScaffold {
                PanelHeader(subtitle: "rows")
            } content: {
                VStack(spacing: 0) {
                    ForEach(0..<model.rows, id: \.self) { _ in Color.clear.frame(height: 40) }
                }
            } footer: {
                PanelFooter("ok", status: .ok)
            }
        }
    }
}

@MainActor
private final class PollingPlugin: PanelPlugin {
    var refreshes = 0
    let descriptor = PanelDescriptor(id: "PanelKitPolling", title: "Polling", symbol: "square",
                                     refresh: .whileShown(.milliseconds(100)))
    func makePanel(context: PanelContext) -> some View { Color.clear.frame(height: 100) }
    func refresh(context: PanelContext) async { refreshes += 1 }
}

@MainActor
private final class PeriodicPlugin: PanelPlugin {
    var refreshes = 0
    var maxConcurrent = 0
    private var active = 0
    var delay: Duration = .milliseconds(10)
    let descriptor = PanelDescriptor(id: "PanelKitPeriodic", title: "Periodic", symbol: "bolt",
                                     refresh: .periodic(background: .milliseconds(80), whileShown: .milliseconds(50)))
    func makePanel(context: PanelContext) -> some View { Color.clear.frame(height: 80) }
    func refresh(context: PanelContext) async {
        active += 1
        maxConcurrent = max(maxConcurrent, active)
        defer { active -= 1 }
        try? await Task.sleep(for: delay)
        refreshes += 1
        context.setStatusItem(PanelStatusItem(symbol: "flame.fill", title: "A100", tone: .warning, tooltip: "Burning"))
    }
}

/// Drives a real status item and panel; needs a logged-in window server session.
@MainActor
final class PanelControllerTests: XCTestCase {
    private func spin(until condition: () -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    func testPanelFitsContentAndKeepsTopEdgeWhenContentGrows() throws {
        _ = NSApplication.shared
        let plugin = GrowingPlugin()
        let controller = PanelController(plugin: plugin)
        // The test runner's status item never reaches the menu bar, so anchor at a fixed point.
        let screen = try XCTUnwrap(NSScreen.main, "needs a logged-in window server session")
        let top = screen.frame.maxY
        controller.anchorOverride = (CGRect(x: screen.frame.midX, y: top - 24, width: 24, height: 24), screen)
        XCTAssertTrue(controller.show())
        defer { controller.hide("test") }
        XCTAssertTrue(spin(until: { plugin.refreshes == 1 }), "onShow refresh runs once")

        _ = spin(until: { false }, timeout: 0.3)
        let small = try XCTUnwrap(controller.window.frame as CGRect?)
        XCTAssertLessThan(small.height, 500, "panel shrinks to content instead of using maxHeight")

        plugin.model.rows = 7
        XCTAssertTrue(spin(until: { controller.window.frame.height >= small.height + 159 }),
                      "grew from \(small.height) to \(controller.window.frame.height)")
        XCTAssertEqual(controller.window.frame.maxY, small.maxY, "top edge stays under the menu bar")

        plugin.model.rows = 40
        XCTAssertTrue(spin(until: { controller.window.frame.height == controller.context.maxHeight }),
                      "caps at available height, got \(controller.window.frame.height)")

        controller.hide("test")
        XCTAssertFalse(controller.context.isVisible)
    }

    func testWhileShownRefreshStopsWhenHidden() throws {
        _ = NSApplication.shared
        let plugin = PollingPlugin()
        let controller = PanelController(plugin: plugin)
        let screen = try XCTUnwrap(NSScreen.main, "needs a logged-in window server session")
        controller.anchorOverride = (CGRect(x: screen.frame.midX, y: screen.frame.maxY - 24, width: 24, height: 24), screen)
        XCTAssertTrue(controller.show())
        XCTAssertTrue(spin(until: { plugin.refreshes >= 3 }), "polls while visible")
        controller.hide("test")
        let stopped = plugin.refreshes
        _ = spin(until: { false }, timeout: 0.5)
        XCTAssertLessThanOrEqual(plugin.refreshes, stopped + 1, "no polling after hide")
    }

    func testPeriodicBackgroundRefreshAndDynamicStatusItem() throws {
        _ = NSApplication.shared
        let plugin = PeriodicPlugin()
        let controller = PanelController(plugin: plugin)
        controller.start()
        defer { controller.stop() }
        XCTAssertTrue(spin(until: { plugin.refreshes >= 2 }), "periodic background refresh runs while hidden")
        XCTAssertEqual(plugin.maxConcurrent, 1, "overlapping refreshes coalesce to single-flight")
        XCTAssertEqual(controller.context.statusItem.title, "A100")
        XCTAssertEqual(controller.context.statusItem.tone, .warning)
        controller.context.resetStatusItem()
        XCTAssertNil(controller.context.statusItem.title)
        XCTAssertEqual(controller.context.statusItem.tone, .normal)
        controller.stop()
        let stopped = plugin.refreshes
        _ = spin(until: { false }, timeout: 0.3)
        XCTAssertEqual(plugin.refreshes, stopped, "background loop stops cleanly on stop()")
    }
}
