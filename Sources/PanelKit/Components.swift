import AppKit
import SwiftUI

/// Standard layout: fixed header, scrolling body, fixed footer.
/// The panel shrinks to the body's height and scrolls only when the screen
/// or `PanelDescriptor.maxHeight` is too small.
public struct PanelScaffold<Header: View, Content: View, Footer: View>: View {
    @EnvironmentObject private var context: PanelContext
    @State private var contentHeight: CGFloat?
    private let header: Header
    private let content: Content
    private let footer: Footer

    public init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content,
                @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                content
                    .padding(PanelStyle.horizontalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height.rounded(.up) }) { height in
                        guard height != contentHeight else { return }
                        contentHeight = height
                        context.invalidateSize()
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: contentHeight ?? .infinity)
            if Footer.self != EmptyView.self {
                Divider()
                footer
            }
        }
    }
}

public extension PanelScaffold where Footer == EmptyView {
    init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.init(header: header, content: content, footer: { EmptyView() })
    }
}

/// Tinted icon tile, title and subtitle, with optional trailing controls.
public struct PanelHeader<Accessory: View>: View {
    @EnvironmentObject private var context: PanelContext
    @Environment(\.panelTint) private var tint
    private let title: String?
    private let subtitle: String?
    private let symbol: String?
    private let accessory: Accessory

    public init(_ title: String? = nil, subtitle: String? = nil, symbol: String? = nil,
                @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol ?? context.descriptor.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: PanelStyle.iconTileSize, height: PanelStyle.iconTileSize)
                .background(tint.opacity(PanelStyle.iconTileOpacity),
                            in: RoundedRectangle(cornerRadius: PanelStyle.iconTileRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? context.descriptor.title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, PanelStyle.horizontalPadding)
        .padding(.vertical, PanelStyle.headerVerticalPadding)
        .background(.background.opacity(PanelStyle.headerFill))
    }
}

public extension PanelHeader where Accessory == EmptyView {
    init(_ title: String? = nil, subtitle: String? = nil, symbol: String? = nil) {
        self.init(title, subtitle: subtitle, symbol: symbol, accessory: { EmptyView() })
    }
}

/// Borderless SF Symbol button for headers and toolbars.
public struct PanelIconButton: View {
    private let symbol: String
    private let help: String
    private let action: () -> Void

    public init(_ symbol: String, help: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Grouped content on a soft rounded background.
public struct PanelCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        content
            .padding(PanelStyle.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(PanelStyle.cardFill),
                        in: RoundedRectangle(cornerRadius: PanelStyle.cardRadius, style: .continuous))
    }
}

/// Section title used above groups of controls.
public struct PanelSectionTitle: View {
    private let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View { Text(title).font(.subheadline.weight(.medium)) }
}

public enum PanelStatus: Equatable, Sendable {
    case ok, warning, error, idle, busy

    var color: Color {
        switch self {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        case .idle, .busy: .secondary
        }
    }
}

public struct PanelStatusIndicator: View {
    private let status: PanelStatus
    public init(_ status: PanelStatus) { self.status = status }

    public var body: some View {
        if status == .busy {
            ProgressView().controlSize(.mini).scaleEffect(0.75)
                .frame(width: 12, height: 12)
        } else {
            Circle().fill(status.color)
                .frame(width: PanelStyle.statusDotSize, height: PanelStyle.statusDotSize)
        }
    }
}

/// Status line plus the "more" menu, which always ends with version and Quit.
public struct PanelFooter<MenuItems: View>: View {
    private let message: String
    private let status: PanelStatus
    private let entries: [PanelMenuItem]?
    private let menuItems: MenuItems

    public init(_ message: String, status: PanelStatus, @ViewBuilder menu: () -> MenuItems) {
        self.message = message
        self.status = status
        self.entries = nil
        self.menuItems = menu()
    }

    public var body: some View {
        HStack(spacing: 7) {
            PanelStatusIndicator(status)
            Text(message).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 4)
            PanelMoreMenu(entries: entries) { menuItems }
        }
        .padding(.horizontal, PanelStyle.footerHorizontalPadding)
        .padding(.vertical, PanelStyle.footerVerticalPadding)
    }
}

public extension PanelFooter where MenuItems == EmptyView {
    /// The "more" menu shows `menu`, or the plugin's `menuItems` when nil. Pass the items
    /// from the view's own body when their enabled state depends on observed data.
    init(_ message: String, status: PanelStatus, menu: [PanelMenuItem]? = nil) {
        self.message = message
        self.status = status
        self.entries = menu
        self.menuItems = EmptyView()
    }
}

/// "More" menu: app items, then the same version / login item / quit block as the
/// status item's right-click menu.
public struct PanelMoreMenu<Items: View>: View {
    @EnvironmentObject private var context: PanelContext
    private let entries: [PanelMenuItem]?
    private let items: Items

    public init(entries: [PanelMenuItem]? = nil, @ViewBuilder items: () -> Items) {
        self.entries = entries
        self.items = items()
    }

    public var body: some View {
        let entries = entries ?? context.menuItems
        Menu {
            items
            ForEach(Array(entries.enumerated()), id: \.offset) { $0.element.button }
            if Items.self != EmptyView.self || !entries.isEmpty { Divider() }
            Text(PanelAppInfo.versionLine(context.descriptor.title))
            Toggle("登录时打开", isOn: Binding(get: { PanelLoginItem.isEnabled }, set: { _ in PanelLoginItem.toggle() }))
            Button("退出 \(context.descriptor.title)") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多")
    }
}
