import AppKit
import Combine
import SwiftUI

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private static let showOverlayKey = "FitbitHR.showOverlay"
    private static let clickThroughKey = "FitbitHR.overlayClickThrough"
    private static let opacityKey = "FitbitHR.overlayOpacity"
    private static let showZoneBadgeKey = "FitbitHR.overlayShowZoneBadge"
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

    @Published var showZoneBadge: Bool {
        didSet {
            UserDefaults.standard.set(showZoneBadge, forKey: Self.showZoneBadgeKey)
        }
    }

    private var panel: OverlayPanel?
    private let liveDisplay: LiveDisplayState
    private var savePositionWorkItem: DispatchWorkItem?
    private var bpmCancellable: AnyCancellable?

    init(liveDisplay: LiveDisplayState) {
        self.liveDisplay = liveDisplay
        self.isVisible = UserDefaults.standard.bool(forKey: Self.showOverlayKey)
        self.isClickThrough = UserDefaults.standard.bool(forKey: Self.clickThroughKey)
        let savedOpacity = UserDefaults.standard.double(forKey: Self.opacityKey)
        self.opacity = savedOpacity >= 0.3 ? savedOpacity : 0.90
        if UserDefaults.standard.object(forKey: Self.showZoneBadgeKey) != nil {
            self.showZoneBadge = UserDefaults.standard.bool(forKey: Self.showZoneBadgeKey)
        } else {
            self.showZoneBadge = true
        }
        super.init()

        // Only show the floating overlay while live BPM data is present
        bpmCancellable = liveDisplay.$bpm
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasBPM in
                self?.updateVisibility(hasBPM: hasBPM)
            }
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.originXKey)
        UserDefaults.standard.removeObject(forKey: Self.originYKey)
        if let panel = panel {
            positionDefault(panel)
        }
    }

    private func updateVisibility(hasBPM: Bool? = nil) {
        let hasLiveBPM = hasBPM ?? (liveDisplay.bpm != nil)
        if isVisible && hasLiveBPM {
            show()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func show() {
        if panel == nil {
            let rootView = OverlayPillView(
                liveDisplay: liveDisplay,
                overlay: self,
                onLock: { [weak self] in self?.isClickThrough = true },
                onHide: { [weak self] in self?.isVisible = false },
                onResetPosition: { [weak self] in self?.resetPosition() }
            )
            let hosting = NSHostingView(rootView: rootView)
            let rect = NSRect(origin: .zero, size: NSSize(width: 216, height: 46))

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
    @ObservedObject var overlay: OverlayWindowController
    let onLock: () -> Void
    let onHide: () -> Void
    let onResetPosition: () -> Void

    @State private var pulseScale: CGFloat = 1.0
    @State private var isHovered = false

    var body: some View {
        let activeColor = liveDisplay.zone?.color ?? .red

        HStack(spacing: 8) {
            Image(systemName: liveDisplay.bpm != nil ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(activeColor)
                .scaleEffect(pulseScale)
                .shadow(color: activeColor.opacity(0.45), radius: 4)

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

            if overlay.showZoneBadge, let zone = liveDisplay.zone {
                Text(zone.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(zone.color.opacity(0.24))
                    .foregroundStyle(zone.color)
                    .clipShape(Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minWidth: 124, maxWidth: 216, minHeight: 44, maxHeight: 44)
        .background(
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(.black.opacity(0.50))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(isHovered ? 0.18 : 0.12), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        (liveDisplay.zone?.color ?? .white).opacity(isHovered ? 0.55 : 0.32),
                        lineWidth: isHovered ? 1.25 : 1
                    )
            )
        )
        .animation(.easeInOut(duration: 0.18), value: liveDisplay.zone)
        .animation(.easeInOut(duration: 0.15), value: isHovered)
        .environment(\.colorScheme, .dark)
        .onHover { hovering in
            isHovered = hovering
        }
        .onChange(of: liveDisplay.bpm) { newBPM in
            guard newBPM != nil else { return }
            withAnimation(.spring(response: 0.16, dampingFraction: 0.45)) {
                pulseScale = 1.15
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                withAnimation(.easeOut(duration: 0.22)) {
                    pulseScale = 1.0
                }
            }
        }
        .contextMenu {
            Button {
                overlay.showZoneBadge.toggle()
            } label: {
                Label(
                    overlay.showZoneBadge ? "Compact Mode (Hide Zone)" : "Show Zone Badge",
                    systemImage: overlay.showZoneBadge ? "rectangle.compress.vertical" : "tag"
                )
            }
            Button(action: onLock) {
                Label("Lock Position (Click-Through)", systemImage: "lock")
            }
            Button(action: onResetPosition) {
                Label("Reset Position", systemImage: "arrow.counterclockwise")
            }
            Divider()
            Button(action: onHide) {
                Label("Hide Overlay", systemImage: "eye.slash")
            }
        }
    }
}
