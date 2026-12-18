import AppKit
import Foundation

/// Entry point for a menu bar panel app.
///
/// ```swift
/// @main enum MyApp { @MainActor static func main() { PanelApp.run(MyPlugin()) } }
/// ```
///
/// Handles, in order: plugin command-line modes, forwarding to an already running
/// instance, then the accessory (no Dock icon) menu bar UI. `--show` opens the
/// first panel after launch.
@MainActor
public enum PanelApp {
    public static func run<Plugin: PanelPlugin>(_ plugin: Plugin) {
        run([plugin])
    }

    public static func run(_ plugins: [any PanelPlugin]) {
        let arguments = CommandLine.arguments
        if let command = PanelCommand.match(plugins.flatMap(\.commands), in: arguments) {
            runCommand(command, arguments: arguments)
        }
        let requestedPanelID = requestedShowPanelID(in: arguments)
        if forwardToRunningInstance(panelID: requestedPanelID) { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = PanelAppDelegate(
            plugins: plugins,
            showOnLaunch: arguments.contains("--show") || requestedPanelID != nil,
            requestedPanelID: requestedPanelID
        )
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    nonisolated static func requestedShowPanelID(in arguments: [String]) -> String? {
        for arg in arguments.dropFirst() where arg.hasPrefix("--show=") {
            let id = String(arg.dropFirst("--show=".count))
            if !id.isEmpty { return id }
        }
        return nil
    }

    private static func runCommand(_ command: PanelCommand, arguments: [String]) -> Never {
        Task { @MainActor in
            do {
                try await command.run(arguments)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        dispatchMain()
    }

    static func showNotification(_ bundleID: String) -> Notification.Name {
        Notification.Name(bundleID + ".panelkit.show")
    }

    /// A second launch asks the running instance to open its panel, then exits.
    private static func forwardToRunningInstance(panelID: String?) -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != me }) else { return false }
        let info: [AnyHashable: Any]? = panelID.map { ["panelID": $0] }
        DistributedNotificationCenter.default().postNotificationName(
            showNotification(id), object: nil, userInfo: info, deliverImmediately: true)
        return true
    }
}

@MainActor
final class PanelAppDelegate: NSObject, NSApplicationDelegate {
    private let plugins: [any PanelPlugin]
    private let showOnLaunch: Bool
    private let requestedPanelID: String?
    private var panels: [any PanelHosting] = []
    private var showObserver: NSObjectProtocol?

    init(plugins: [any PanelPlugin], showOnLaunch: Bool, requestedPanelID: String? = nil) {
        self.plugins = plugins
        self.showOnLaunch = showOnLaunch
        self.requestedPanelID = requestedPanelID
    }

    private func targetPanel(id: String? = nil) -> (any PanelHosting)? {
        if let id, let match = panels.first(where: { $0.id == id }) { return match }
        return panels.first
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panels = plugins.map { Self.makeHost($0) }
        panels.forEach { $0.start() }
        if let id = Bundle.main.bundleIdentifier {
            showObserver = DistributedNotificationCenter.default().addObserver(
                forName: PanelApp.showNotification(id), object: nil, queue: .main
            ) { [weak self] note in
                let panelID = note.userInfo?["panelID"] as? String
                MainActor.assumeIsolated { _ = self?.targetPanel(id: panelID)?.show() }
            }
        }
        if showOnLaunch || plugins.first?.descriptor.showsOnLaunch == true {
            showWhenPlaced(panelID: requestedPanelID, attempts: 40)
        }
    }

    /// The status item is placed asynchronously after launch; retry until it can anchor the panel.
    private func showWhenPlaced(panelID: String?, attempts: Int) {
        guard let panel = targetPanel(id: panelID), !panel.show(), attempts > 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.showWhenPlaced(panelID: panelID, attempts: attempts - 1)
        }
    }

    private static func makeHost<Plugin: PanelPlugin>(_ plugin: Plugin) -> any PanelHosting {
        PanelController(plugin: plugin)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        targetPanel()?.show()
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        for panel in panels where panel.isVisible { panel.relayout() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        plugins.forEach { $0.open(urls) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        panels.forEach { $0.stop() }
        plugins.forEach { $0.willTerminate() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
