import SwiftUI

/// Shared design tokens for every panel. Change a value here, not in an app.
public enum PanelStyle {
    public static let defaultWidth: CGFloat = 360
    public static let cornerRadius: CGFloat = 14

    public static let horizontalPadding: CGFloat = 18
    public static let headerVerticalPadding: CGFloat = 14
    public static let footerHorizontalPadding: CGFloat = 16
    public static let footerVerticalPadding: CGFloat = 10
    public static let sectionSpacing: CGFloat = 18

    public static let iconTileSize: CGFloat = 34
    public static let iconTileRadius: CGFloat = 9
    public static let iconTileOpacity: Double = 0.11

    public static let cardRadius: CGFloat = 12
    public static let cardPadding: CGFloat = 14
    public static let controlRadius: CGFloat = 8

    public static let headerFill: Double = 0.35
    public static let cardFill: Double = 0.5
    public static let statusDotSize: CGFloat = 6
}

private struct PanelTintKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

public extension EnvironmentValues {
    /// The current plugin's tint, set by the host.
    var panelTint: Color {
        get { self[PanelTintKey.self] }
        set { self[PanelTintKey.self] = newValue }
    }
}
