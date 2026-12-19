import AppKit
import SwiftUI

/// How the host refreshes a plugin.
/// `.manual`, `.onShow`, and `.whileShown` run nothing while the panel is hidden.
/// `.periodic` adds a controlled background loop that also refreshes on Mac wake.
public enum RefreshPolicy: Equatable, Sendable {
    /// The host never calls `refresh(context:)`.
    case manual
    /// Call `refresh(context:)` once each time the panel opens.
    case onShow
    /// Call `refresh(context:)` when the panel opens, then repeat at this interval until it closes.
    case whileShown(Duration)
    /// Call `refresh(context:)` on launch, on wake, and periodically in the background;
    /// while the panel is open, optionally poll faster using `whileShown`.
    case periodic(background: Duration, whileShown: Duration? = nil)
}

/// Live presentation of the menu bar status item.
public struct PanelStatusItem: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        /// Monochrome template symbol matching the system menu bar.
        case normal
        /// Tinted with the plugin's `PanelDescriptor.tint`.
        case accent
        /// Highlighted in orange to signal active burn or attention needed.
        case warning
        /// Highlighted in red to signal an error or critical state.
        case error
    }

    public var symbol: String
    /// Optional compact text next to the symbol (e.g. `A100 9.6/h`).
    public var title: String?
    public var tone: Tone
    public var tooltip: String?

    public init(symbol: String, title: String? = nil, tone: Tone = .normal, tooltip: String? = nil) {
        self.symbol = symbol
        self.title = title
        self.tone = tone
        self.tooltip = tooltip
    }
}

/// Static description of one menu bar panel.
public struct PanelDescriptor {
    /// Stable identifier; used as the status item autosave name.
    public var id: String
    public var title: String
    /// SF Symbol for the status item and the default header tile.
    public var symbol: String
    public var tint: Color
    public var width: CGFloat
    /// Upper bound for the panel height; the visible screen area may lower it further.
    public var maxHeight: CGFloat
    public var tooltip: String?
    public var refresh: RefreshPolicy
    /// Open the panel on every launch, not only with `--show`.
    public var showsOnLaunch: Bool

    public init(id: String, title: String, symbol: String, tint: Color = .accentColor,
                width: CGFloat = PanelStyle.defaultWidth, maxHeight: CGFloat = 560,
                tooltip: String? = nil, refresh: RefreshPolicy = .onShow, showsOnLaunch: Bool = false) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.width = width
        self.maxHeight = maxHeight
        self.tooltip = tooltip
        self.refresh = refresh
        self.showsOnLaunch = showsOnLaunch
    }
}

/// A command-line mode that runs instead of the menu bar UI, e.g. `--probe` or `--list`.
public struct PanelCommand {
    public let flag: String
    public let run: @MainActor (_ arguments: [String]) async throws -> Void

    public init(_ flag: String, run: @escaping @MainActor (_ arguments: [String]) async throws -> Void) {
        self.flag = flag
        self.run = run
    }

    /// The first command whose flag appears in the arguments, in declaration order.
    public static func match(_ commands: [PanelCommand], in arguments: [String]) -> PanelCommand? {
        let given = Set(arguments.dropFirst())
        return commands.first { given.contains($0.flag) }
    }
}

/// One menu bar panel. PanelKit owns the status item, window, placement,
/// dismissal and refresh scheduling; the plugin owns its data and SwiftUI content.
@MainActor
public protocol PanelPlugin: AnyObject {
    associatedtype Panel: View

    var descriptor: PanelDescriptor { get }
    var commands: [PanelCommand] { get }

    /// Called once; the returned view lives for the whole process.
    func makePanel(context: PanelContext) -> Panel

    /// After the status item exists, before any panel is shown.
    func didLaunch(context: PanelContext)
    /// Before the panel is placed and ordered front.
    func panelWillShow()
    /// Scheduled according to `descriptor.refresh` (coalesced so calls never overlap).
    func refresh(context: PanelContext) async
    func panelDidHide()
    /// URLs delivered to the app (custom URL schemes, `open -a`).
    func open(_ urls: [URL])
    /// Key presses while the panel is key and no text field is editing.
    /// Return true to consume the event; Esc closes the panel unless consumed.
    func panelKeyDown(_ event: NSEvent) -> Bool
    /// Stop helper processes and connections before the app exits.
    func willTerminate()
    /// App-specific actions, read each time a menu opens. Shown both in the status
    /// item's right-click menu and the footer's "more" menu, above the standard items.
    var menuItems: [PanelMenuItem] { get }
}

public extension PanelPlugin {
    var commands: [PanelCommand] { [] }
    func didLaunch(context: PanelContext) {}
    func panelWillShow() {}
    func refresh(context: PanelContext) async {}
    func panelDidHide() {}
    func open(_ urls: [URL]) {}
    func panelKeyDown(_ event: NSEvent) -> Bool { false }
    func willTerminate() {}
    var menuItems: [PanelMenuItem] { [] }
}

/// Live state shared between the host and the plugin's views.
@MainActor
public final class PanelContext: ObservableObject {
    public let descriptor: PanelDescriptor
    @Published public internal(set) var isVisible = false
    /// When pinned, outside clicks do not auto-dismiss the panel (useful during multi-file drag-and-drop).
    @Published public var isPinned = false
    /// Height currently available to the panel (descriptor limit and screen space).
    @Published public internal(set) var maxHeight: CGFloat
    /// Current status item presentation (icon, optional compact title, tone, tooltip).
    @Published public internal(set) var statusItem: PanelStatusItem

    var onClose: () -> Void = {}
    var onInvalidateSize: () -> Void = {}
    var onUpdateStatusItem: (PanelStatusItem) -> Void = { _ in }
    var menuItemsProvider: () -> [PanelMenuItem] = { [] }

    /// The plugin's current menu items.
    public var menuItems: [PanelMenuItem] { menuItemsProvider() }

    init(descriptor: PanelDescriptor) {
        self.descriptor = descriptor
        self.maxHeight = descriptor.maxHeight
        self.statusItem = PanelStatusItem(
            symbol: descriptor.symbol,
            title: nil,
            tone: .normal,
            tooltip: descriptor.tooltip ?? descriptor.title
        )
    }

    /// Hide the panel, e.g. after launching something.
    public func close() { onClose() }

    /// Ask the host to re-measure the content. `PanelScaffold` calls this automatically;
    /// custom layouts call it when their ideal height changes.
    public func invalidateSize() { onInvalidateSize() }

    /// Update the menu bar status item dynamically (icon, compact title, warning/error tone, tooltip).
    public func setStatusItem(_ item: PanelStatusItem) {
        guard item != statusItem else { return }
        statusItem = item
        onUpdateStatusItem(item)
    }

    /// Reset the menu bar status item back to `descriptor`'s default monochrome icon.
    public func resetStatusItem() {
        setStatusItem(PanelStatusItem(
            symbol: descriptor.symbol,
            title: nil,
            tone: .normal,
            tooltip: descriptor.tooltip ?? descriptor.title
        ))
    }
}
