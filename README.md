# PanelKit

A lightweight SwiftPM framework for building native macOS 14+ menu bar popover panel apps.

Implement one `PanelPlugin` protocol; `PanelKit` handles the status bar item, non-activating `NSPanel` floating window, multi-display positioning, debounced auto-dismiss, unified right-click menu, login item (`SMAppService`), refresh scheduling, single-instance forwarding, CLI probe commands, and headless `--snapshot` rendering.

## Requirements

- macOS 14.0+
- Swift 5.9+

## Installation

Add `PanelKit` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/ProductivityToys/PanelKit.git", from: "0.1.0"),
]
```

And link it in your executable target:

```swift
.product(name: "PanelKit", package: "PanelKit")
```

## Quick Start

```swift
import PanelKit
import SwiftUI

@main
enum MyPanelApp {
    @MainActor static func main() {
        PanelApp.run(MyPlugin())
    }
}

@MainActor
final class MyPlugin: PanelPlugin {
    let descriptor = PanelDescriptor(
        id: "MyPanel",
        title: "My Panel",
        symbol: "bolt",
        tint: .teal,
        width: 360,
        maxHeight: 560,
        refresh: .whileShown(.seconds(10))
    )

    var commands: [PanelCommand] {
        [PanelCommand("--probe") { _ in print("ok") }]
    }

    func makePanel(context: PanelContext) -> some View {
        Text("Hello from PanelKit")
            .padding()
    }

    func refresh(context: PanelContext) async {
        // Fetch state and optionally update the status bar item:
        // context.setStatusItem(PanelStatusItem(symbol: "bolt.fill", title: "Ready", tone: .normal))
    }
}
```

## Highlights

- **Non-activating floating panel**: opens cleanly under the menu bar icon without stealing focus from full-screen or active apps.
- **Dynamic status item**: update icon, compact text label, tooltip, and semantic tone (`.normal`, `.accent`, `.warning`, `.error`) from background refreshes.
- **Smart refresh policies**: `.manual`, `.whileShown(interval)`, or `.periodic(visible:hidden:)` with automatic wake-from-sleep catch-up and single-flight re-entrancy protection.
- **Unified status-bar UX**: left-click toggles the panel; right-click or Control-click opens a consistent native menu (Open, custom `menuItems`, Version, Launch at Login, Quit).
- **Composable UI primitives**: `PanelShell`, `PanelHeader`, `PanelFooter`, `PanelCard`, `PanelSectionTitle`, `PanelStatusPill`, and `PanelRow`.
- **Headless snapshot testing**: pass `--snapshot /path/to/out.png` to capture the live panel window cleanly without requiring Screen Recording permission.

## Testing

```bash
swift test
```

## License

MIT — © 2026 [Productivity Toys](https://productivitytoys.com)
