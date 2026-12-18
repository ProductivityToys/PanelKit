import AppKit
import ServiceManagement
import SwiftUI

/// An app-specific menu action, rendered as an `NSMenuItem` in the status item's
/// right-click menu and as a SwiftUI `Button` in the footer's "more" menu.
public struct PanelMenuItem {
    enum Kind {
        case action(title: String, symbol: String?, isEnabled: Bool, run: @MainActor () -> Void)
        case separator
    }

    let kind: Kind

    public static func action(_ title: String, symbol: String? = nil, isEnabled: Bool = true,
                              _ run: @escaping @MainActor () -> Void) -> PanelMenuItem {
        PanelMenuItem(kind: .action(title: title, symbol: symbol, isEnabled: isEnabled, run: run))
    }

    public static let separator = PanelMenuItem(kind: .separator)
}

enum PanelAppInfo {
    static var version: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func versionLine(_ title: String) -> String {
        [title, version].compactMap { $0 }.joined(separator: " ")
    }
}

/// Login item state through `SMAppService`; only the app bundle itself is registered.
@MainActor
enum PanelLoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func toggle() {
        do {
            if isEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法更改登录时打开"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// The status item's right-click menu: open panel, app items, then the standard
/// version / login item / quit block shared by every PanelKit app.
@MainActor
final class PanelStatusMenu: NSObject, NSMenuDelegate {
    private let descriptor: PanelDescriptor
    private let items: () -> [PanelMenuItem]
    private let showPanel: () -> Void
    private var actions: [@MainActor () -> Void] = []
    var onClose: () -> Void = {}

    init(descriptor: PanelDescriptor, items: @escaping () -> [PanelMenuItem], showPanel: @escaping () -> Void) {
        self.descriptor = descriptor
        self.items = items
        self.showPanel = showPanel
    }

    func make() -> NSMenu {
        actions.removeAll()
        let menu = NSMenu(title: descriptor.title)
        menu.autoenablesItems = false
        menu.delegate = self
        menu.addItem(item("打开 \(descriptor.title)", symbol: descriptor.symbol, run: showPanel))
        let custom = items()
        if !custom.isEmpty { menu.addItem(.separator()) }
        for entry in custom {
            switch entry.kind {
            case .separator:
                menu.addItem(.separator())
            case let .action(title, symbol, isEnabled, run):
                let menuItem = item(title, symbol: symbol, run: run)
                menuItem.isEnabled = isEnabled
                menu.addItem(menuItem)
            }
        }
        menu.addItem(.separator())
        let version = NSMenuItem(title: PanelAppInfo.versionLine(descriptor.title), action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let login = item("登录时打开", symbol: nil) { PanelLoginItem.toggle() }
        login.state = PanelLoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        let quit = item("退出 \(descriptor.title)", symbol: nil) { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        menu.addItem(quit)
        return menu
    }

    private func item(_ title: String, symbol: String?, run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: #selector(runItem(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.tag = actions.count
        if let symbol { menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        actions.append(run)
        return menuItem
    }

    @objc private func runItem(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        // Actions are delivered after menuDidClose; detach on the next turn so they still run.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onClose() } }
    }
}

extension PanelMenuItem {
    @MainActor @ViewBuilder var button: some View {
        switch kind {
        case .separator:
            Divider()
        case let .action(title, symbol, isEnabled, run):
            Group {
                if let symbol {
                    Button { run() } label: { Label(title, systemImage: symbol) }
                } else {
                    Button(title) { run() }
                }
            }
            .disabled(!isEnabled)
        }
    }
}
