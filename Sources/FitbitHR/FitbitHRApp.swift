import SwiftUI

@main
struct FitbitHRApp: App {
    @StateObject private var manager: HeartRateManager
    @StateObject private var overlay: OverlayWindowController

    init() {
        let hrManager = HeartRateManager()
        _manager = StateObject(wrappedValue: hrManager)
        _overlay = StateObject(wrappedValue: OverlayWindowController(liveDisplay: hrManager.liveDisplay))
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(
                manager: manager,
                liveDisplay: manager.liveDisplay,
                overlay: overlay
            )
        } label: {
            MenuBarLabel(liveDisplay: manager.liveDisplay, overlay: overlay)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Observes LiveDisplayState and OverlayWindowController so the menu bar hides BPM when the overlay is shown.
struct MenuBarLabel: View {
    @ObservedObject var liveDisplay: LiveDisplayState
    @ObservedObject var overlay: OverlayWindowController

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: liveDisplay.bpm != nil ? "heart.fill" : "heart")
                .symbolRenderingMode(.hierarchical)
            if !overlay.isVisible, let bpm = liveDisplay.bpm {
                Text("\(bpm)")
                    .monospacedDigit()
            }
        }
    }
}
