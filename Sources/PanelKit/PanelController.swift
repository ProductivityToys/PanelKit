import AppKit
import OSLog
import SwiftUI

let panelLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.productivitytoys.panelkit", category: "Panel")

@MainActor
protocol PanelHosting: AnyObject {
    var id: String { get }
    var isVisible: Bool { get }
    func start()
    func stop()
    @discardableResult func show() -> Bool
    func hide(_ reason: String)
    func toggle()
    func relayout()
}

/// Borderless, non-activating panel: takes keyboard focus without activating
/// the app, so other apps keep their menus and focus state.
final class PanelWindow: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        // Floating: above other apps' windows, but below this app's alerts and modal panels.
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .utilityWindow
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

struct PanelRoot<Content: View>: View {
    @ObservedObject var context: PanelContext
    let content: Content

    var body: some View {
        content
            .frame(width: context.descriptor.width)
            .clipShape(RoundedRectangle(cornerRadius: PanelStyle.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PanelStyle.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .environmentObject(context)
            .environment(\.panelTint, context.descriptor.tint)
            .tint(context.descriptor.tint)
    }
}

/// Transparent overlay over `NSStatusBarButton` that accepts file/URL drag-and-drop
/// (auto-opening the panel on hover) while forwarding mouse clicks to the button underneath.
private final class StatusItemDropView: NSView {
    var onDragEntered: (() -> Void)?
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .URL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }
    override func otherMouseDown(with event: NSEvent) { superview?.otherMouseDown(with: event) }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onDragEntered?()
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        var urls: [URL] = []
        if let objs = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            urls.append(contentsOf: objs)
        }
        if urls.isEmpty, let text = pb.string(forType: .string) {
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: trimmed), url.scheme != nil {
                    urls.append(url)
                }
            }
        }
        guard !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

@MainActor
final class PanelController<Plugin: PanelPlugin>: NSObject, PanelHosting {
    let plugin: Plugin
    let context: PanelContext
    private let statusItem: NSStatusItem
    let window = PanelWindow()
    private let hosting: NSHostingController<PanelRoot<Plugin.Panel>>
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var wakeObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private var backgroundRefreshTask: Task<Void, Never>?
    private var activeRefreshTask: Task<Void, Never>?
    private var relayoutQueued = false
    private var statusMenu: PanelStatusMenu!

    var id: String { context.descriptor.id }

    init(plugin: Plugin) {
        self.plugin = plugin
        let descriptor = plugin.descriptor
        context = PanelContext(descriptor: descriptor)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        hosting = NSHostingController(rootView: PanelRoot(context: context, content: plugin.makePanel(context: context)))
        super.init()

        statusItem.autosaveName = descriptor.id
        if let button = statusItem.button {
            button.setAccessibilityLabel(descriptor.title)
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            let dropView = StatusItemDropView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onDragEntered = { [weak self] in
                Task { @MainActor [weak self] in _ = self?.show() }
            }
            dropView.onDropURLs = { [weak self] urls in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    _ = self.show()
                    self.plugin.open(urls)
                }
            }
            button.addSubview(dropView)
        }
        applyStatusItem(context.statusItem, relayoutIfVisible: false)
        statusMenu = PanelStatusMenu(descriptor: descriptor, items: { [weak plugin] in plugin?.menuItems ?? [] },
                                     showPanel: { [weak self] in self?.show() })
        statusMenu.onClose = { [weak self] in self?.statusItem.menu = nil }

        // The host decides the window size; SwiftUI must not resize it behind our back.
        hosting.sizingOptions = []
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: PanelStyle.cornerRadius)
        hosting.view.autoresizingMask = [.width, .height]
        effect.addSubview(hosting.view)
        window.contentView = effect
        window.title = descriptor.title
        window.onCancel = { [weak self] in self?.hide("escape") }

        context.onClose = { [weak self] in self?.hide() }
        context.onInvalidateSize = { [weak self] in self?.queueRelayout() }
        context.onUpdateStatusItem = { [weak self] item in self?.applyStatusItem(item, relayoutIfVisible: true) }
        context.menuItemsProvider = { [weak plugin] in plugin?.menuItems ?? [] }
    }

    func start() {
        plugin.didLaunch(context: context)
        if case let .periodic(background, _) = context.descriptor.refresh {
            startBackgroundRefresh(interval: background)
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = nil
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        removeMonitors()
    }

    private func applyStatusItem(_ item: PanelStatusItem, relayoutIfVisible: Bool) {
        guard let button = statusItem.button else { return }
        let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTitle = (title?.isEmpty == false)
        statusItem.length = hasTitle ? NSStatusItem.variableLength : NSStatusItem.squareLength

        let baseImage = NSImage(systemSymbolName: item.symbol, accessibilityDescription: context.descriptor.title)
        let symbolColor: NSColor? = switch item.tone {
        case .normal: nil
        case .accent: NSColor(context.descriptor.tint)
        case .warning: NSColor.systemOrange
        case .error: NSColor.systemRed
        }
        if let symbolColor, let configured = baseImage?.withSymbolConfiguration(.init(paletteColors: [symbolColor])) {
            configured.isTemplate = false
            button.image = configured
        } else {
            baseImage?.isTemplate = true
            button.image = baseImage
        }

        if let title, hasTitle {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            var attrs: [NSAttributedString.Key: Any] = [.font: font]
            if let symbolColor { attrs[.foregroundColor] = symbolColor }
            button.attributedTitle = NSAttributedString(string: " " + title, attributes: attrs)
            button.imagePosition = .imageLeft
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.imagePosition = .imageOnly
        }
        button.toolTip = item.tooltip ?? context.descriptor.tooltip ?? context.descriptor.title
        if relayoutIfVisible && isVisible { queueRelayout() }
    }

    var isVisible: Bool { window.isVisible }

    /// Left click toggles the panel; right click or Control-click opens the shared menu.
    @objc private func statusItemClicked() {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
        } else if isVisible {
            hide("status item")
        } else {
            show()
        }
    }

    private func showStatusMenu() {
        hide("status menu")
        // Attaching the menu only for this click keeps left click free for the panel
        // and gives the native highlighted status item while the menu is open.
        statusItem.menu = statusMenu.make()
        statusItem.button?.performClick(nil)
    }

    func toggle() { if isVisible { hide() } else { show() } }

    @discardableResult func show() -> Bool {
        guard !isVisible else { return true }
        guard let placement = placement() else {
            panelLog.notice("\(self.context.descriptor.id, privacy: .public) show skipped: status item not placed")
            return false
        }
        context.maxHeight = placement.available
        plugin.panelWillShow()
        // Lay out once at full height so measured content settles before the first frame.
        let full = PanelLayout.frame(anchor: placement.anchor, visible: placement.visible,
                                     size: CGSize(width: context.descriptor.width, height: placement.available))
        window.setFrame(full, display: false)
        hosting.view.frame = window.contentView?.bounds ?? .zero
        hosting.view.layoutSubtreeIfNeeded()
        relayout()
        window.makeKeyAndOrderFront(nil)
        context.isVisible = true
        installMonitors()
        startRefresh()
        panelLog.notice("\(self.context.descriptor.id, privacy: .public) shown at \(NSStringFromRect(self.window.frame), privacy: .public) anchor \(NSStringFromRect(placement.anchor), privacy: .public) screen \(NSStringFromRect(self.window.screen?.frame ?? .zero), privacy: .public)")
        if let path = ProcessInfo.processInfo.environment["PANELKIT_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.snapshot(to: path) }
        }
        return true
    }

    /// Debug aid: writes the panel content to a PNG without needing screen-recording permission.
    /// The behind-window blur is not captured, only the SwiftUI content.
    private func snapshot(to path: String) {
        guard isVisible, let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        FileHandle.standardError.write(Data("PanelKit snapshot \(path) frame \(NSStringFromRect(window.frame)) available \(context.maxHeight)\n".utf8))
    }

    func hide(_ reason: String = "request") {
        guard isVisible else { return }
        panelLog.notice("\(self.context.descriptor.id, privacy: .public) hidden: \(reason, privacy: .public)")
        window.orderOut(nil)
        context.isVisible = false
        removeMonitors()
        refreshTask?.cancel()
        refreshTask = nil
        plugin.panelDidHide()
    }

    func relayout() {
        relayoutQueued = false
        guard let placement = placement() else { return }
        if context.maxHeight != placement.available { context.maxHeight = placement.available }
        let width = context.descriptor.width
        let ideal = hosting.sizeThatFits(in: CGSize(width: width, height: placement.available))
        let size = CGSize(width: width, height: min(placement.available, ideal.height.rounded(.up)))
        let frame = PanelLayout.frame(anchor: placement.anchor, visible: placement.visible, size: size)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: isVisible)
        window.invalidateShadow()
    }

    private func queueRelayout() {
        guard !relayoutQueued else { return }
        relayoutQueued = true
        DispatchQueue.main.async { [weak self] in self?.relayout() }
    }

    /// Tests anchor the panel here instead of at the status item.
    var anchorOverride: (anchor: CGRect, screen: NSScreen)?

    private func placement() -> (anchor: CGRect, visible: CGRect, available: CGFloat)? {
        let anchor: CGRect, screen: NSScreen
        if let anchorOverride {
            (anchor, screen) = anchorOverride
        } else {
            guard let button = statusItem.button, let buttonWindow = button.window,
                  let buttonScreen = buttonWindow.screen ?? NSScreen.main else {
                panelLog.notice("\(self.context.descriptor.id, privacy: .public) placement nil: button=\(self.statusItem.button != nil) window=\(self.statusItem.button?.window != nil)")
                return nil
            }
            anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            screen = buttonScreen
            // Right after launch the item slides into the menu bar; anchor only once it reaches the top.
            guard anchor.maxY >= screen.visibleFrame.maxY else {
                panelLog.notice("\(self.context.descriptor.id, privacy: .public) placement off-bar: anchor=\(NSStringFromRect(anchor), privacy: .public) visible=\(NSStringFromRect(screen.visibleFrame), privacy: .public) frame=\(NSStringFromRect(screen.frame), privacy: .public)")
                return nil
            }
        }
        let visible = screen.visibleFrame
        let available = PanelLayout.availableHeight(anchor: anchor, visible: visible, limit: context.descriptor.maxHeight)
        return available > 0 ? (anchor, visible, available) : nil
    }

    private var statusButtonFrame: CGRect? {
        guard let button = statusItem.button, let buttonWindow = button.window else { return nil }
        return buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
    }

    // Monitors exist only while the panel is visible, so a hidden panel costs nothing.
    private func installMonitors() {
        removeMonitors()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            guard let self, !self.context.isPinned else { return event }
            // Clicks in this app's own alert (e.g. a confirmation the panel opened) keep the panel.
            if event.window !== self.window, event.window !== self.statusItem.button?.window,
               NSApp.modalWindow == nil {
                self.hide("click in another window")
            }
            return event
        }) { monitors.append(local) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            // Plugins get keys first (Esc included), except while a text field is being edited.
            guard let self, event.window === self.window,
                  !(self.window.firstResponder is NSTextView),
                  self.plugin.panelKeyDown(event) else { return event }
            return nil
        }) { monitors.append(keys) }
        // Dismiss on outside right/other mouseDown immediately, and on outside leftMouseUp so
        // starting a file drag in Finder (leftMouseDown outside -> drag into panel -> leftMouseUp inside)
        // never collapses the panel mid-drag.
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp, .rightMouseDown, .otherMouseDown],
            handler: { [weak self] _ in
                guard let self, !self.context.isPinned else { return }
                let point = NSEvent.mouseLocation
                guard self.statusButtonFrame?.contains(point) != true, !self.window.frame.contains(point) else { return }
                self.hide("outside click at \(NSStringFromPoint(point))")
            }
        ) { monitors.append(global) }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.context.isPinned else { return }
                self.hide("space changed")
            }
        })
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
    }

    /// Coalesces overlapping refresh triggers so external helpers never stack up.
    @discardableResult
    private func triggerRefresh() -> Task<Void, Never> {
        if let existing = activeRefreshTask { return existing }
        let task = Task { [weak self] in
            defer { self?.activeRefreshTask = nil }
            guard let self else { return }
            await self.plugin.refresh(context: self.context)
        }
        activeRefreshTask = task
        return task
    }

    private func startBackgroundRefresh(interval: Duration) {
        backgroundRefreshTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.triggerRefresh() }
        }
        backgroundRefreshTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.triggerRefresh().value
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    private func startRefresh() {
        switch context.descriptor.refresh {
        case .manual:
            break
        case .onShow:
            // Not cancelled on hide: a one-shot refresh may be mid hardware/network operation.
            _ = triggerRefresh()
        case .whileShown(let interval):
            refreshTask?.cancel()
            refreshTask = Task { [weak self] in
                while let self, !Task.isCancelled {
                    await self.triggerRefresh().value
                    do { try await Task.sleep(for: interval) } catch { return }
                }
            }
        case let .periodic(_, whileShown):
            if let interval = whileShown {
                refreshTask?.cancel()
                refreshTask = Task { [weak self] in
                    while let self, !Task.isCancelled {
                        await self.triggerRefresh().value
                        do { try await Task.sleep(for: interval) } catch { return }
                    }
                }
            } else {
                _ = triggerRefresh()
            }
        }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
