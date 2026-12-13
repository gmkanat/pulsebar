import AppKit
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private static let showOverlayKey = "FitbitHR.showOverlay"
    private static let clickThroughKey = "FitbitHR.overlayClickThrough"
    private static let opacityKey = "FitbitHR.overlayOpacity"
    private static let originXKey = "FitbitHR.overlayOriginX"
    private static let originYKey = "FitbitHR.overlayOriginY"

    @Published var isVisible: Bool {
        didSet {
            UserDefaults.standard.set(isVisible, forKey: Self.showOverlayKey)
            updateVisibility()
        }
    }

    @Published var isClickThrough: Bool {
        didSet {
            UserDefaults.standard.set(isClickThrough, forKey: Self.clickThroughKey)
            panel?.ignoresMouseEvents = isClickThrough
        }
    }

    /// Window-level opacity (0.30 ... 1.0) composited by WindowServer with zero SwiftUI re-render
    @Published var opacity: Double {
        didSet {
            UserDefaults.standard.set(opacity, forKey: Self.opacityKey)
            panel?.alphaValue = CGFloat(opacity)
        }
    }

    private var panel: OverlayPanel?
    private let liveDisplay: LiveDisplayState
    private var savePositionWorkItem: DispatchWorkItem?

    init(liveDisplay: LiveDisplayState) {
        self.liveDisplay = liveDisplay
        self.isVisible = UserDefaults.standard.bool(forKey: Self.showOverlayKey)
        self.isClickThrough = UserDefaults.standard.bool(forKey: Self.clickThroughKey)
        let savedOpacity = UserDefaults.standard.double(forKey: Self.opacityKey)
        self.opacity = savedOpacity >= 0.3 ? savedOpacity : 0.90
        super.init()

        if isVisible {
            DispatchQueue.main.async { [weak self] in
                self?.show()
            }
        }
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.originXKey)
        UserDefaults.standard.removeObject(forKey: Self.originYKey)
        if let panel = panel {
            positionDefault(panel)
        }
    }

    private func updateVisibility() {
        if isVisible {
            show()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func show() {
        if panel == nil {
            let rootView = OverlayPillView(
                liveDisplay: liveDisplay,
                onLock: { [weak self] in self?.isClickThrough = true },
                onHide: { [weak self] in self?.isVisible = false },
                onResetPosition: { [weak self] in self?.resetPosition() }
            )
            let hosting = NSHostingView(rootView: rootView)
            let rect = NSRect(origin: .zero, size: NSSize(width: 212, height: 46))

            let newPanel = OverlayPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.contentView = hosting
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.level = .statusBar
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            newPanel.isMovableByWindowBackground = true
            newPanel.hidesOnDeactivate = false
            newPanel.ignoresMouseEvents = isClickThrough
            newPanel.alphaValue = CGFloat(opacity)
            newPanel.delegate = self

            restoreOrDefaultPosition(newPanel)
            self.panel = newPanel
        }

        panel?.ignoresMouseEvents = isClickThrough
        panel?.alphaValue = CGFloat(opacity)
        panel?.orderFrontRegardless()
    }

    private func restoreOrDefaultPosition(_ panel: NSPanel) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.originXKey) != nil,
           defaults.object(forKey: Self.originYKey) != nil {
            let x = defaults.double(forKey: Self.originXKey)
            let y = defaults.double(forKey: Self.originYKey)
            let savedPoint = NSPoint(x: x, y: y)
            let onScreen = NSScreen.screens.contains { $0.frame.contains(savedPoint) }
            if onScreen {
                panel.setFrameOrigin(savedPoint)
                return
            }
        }
        positionDefault(panel)
    }

    private func positionDefault(_ panel: NSPanel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let margin: CGFloat = 24
        let x = screen.visibleFrame.maxX - panel.frame.width - margin
        let y = screen.visibleFrame.maxY - panel.frame.height - margin
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func windowDidMove(_ notification: Notification) {
        guard let origin = panel?.frame.origin else { return }
        savePositionWorkItem?.cancel()
        let workItem = DispatchWorkItem {
            UserDefaults.standard.set(origin.x, forKey: Self.originXKey)
            UserDefaults.standard.set(origin.y, forKey: Self.originYKey)
        }
        savePositionWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }
}

/// Ultra-lightweight overlay pill: observes ONLY LiveDisplayState (re-renders only when BPM or zone changes).
/// Zero per-second CoreAnimation wakeups.
struct OverlayPillView: View {
    @ObservedObject var liveDisplay: LiveDisplayState
    let onLock: () -> Void
    let onHide: () -> Void
    let onResetPosition: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: liveDisplay.bpm != nil ? "heart.fill" : "heart")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(liveDisplay.zone?.color ?? .red)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(liveDisplay.bpm.map(String.init) ?? "--")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: liveDisplay.bpm)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white)

                Text("BPM")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white.opacity(0.65))
            }

            if let zone = liveDisplay.zone {
                Text(zone.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(zone.color.opacity(0.24))
                    .foregroundStyle(zone.color)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 212, height: 46)
        .background(
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(.black.opacity(0.48))
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        (liveDisplay.zone?.color ?? .white).opacity(0.32),
                        lineWidth: 1
                    )
            )
        )
        .environment(\.colorScheme, .dark)
        .contextMenu {
            Button("Lock Position (Click-Through)", action: onLock)
            Button("Reset Position", action: onResetPosition)
            Divider()
            Button("Hide Overlay", action: onHide)
        }
    }
}
