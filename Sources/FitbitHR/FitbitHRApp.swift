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
            MenuBarLabel(liveDisplay: manager.liveDisplay)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Observes ONLY LiveDisplayState so the menu bar redraws strictly when BPM changes.
struct MenuBarLabel: View {
    @ObservedObject var liveDisplay: LiveDisplayState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: liveDisplay.bpm != nil ? "heart.fill" : "heart")
                .symbolRenderingMode(.hierarchical)
            if let bpm = liveDisplay.bpm {
                Text("\(bpm)")
                    .monospacedDigit()
            } else {
                Text("--")
                    .monospacedDigit()
            }
        }
    }
}
