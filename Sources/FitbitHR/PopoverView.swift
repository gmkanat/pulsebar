import AppKit
import Charts
import ServiceManagement
import SwiftUI

struct PopoverView: View {
    @ObservedObject var manager: HeartRateManager
    @ObservedObject var liveDisplay: LiveDisplayState
    @ObservedObject var overlay: OverlayWindowController

    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)
    @State private var showSettings = false
    @State private var pulseScale: CGFloat = 1.0
    @State private var hoveredDeviceID: UUID?
    @State private var hoveredSample: HeartRateSample?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if manager.connectionState.isConnected {
                liveBPMCard
                chartSection
            } else {
                scannerSection
            }

            overlayControlsSection

            if showSettings {
                settingsSection
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 332)
        .onAppear {
            manager.setPopoverOpen(true)
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        .onDisappear {
            manager.setPopoverOpen(false)
            hoveredSample = nil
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
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 8) {
            if case .connecting = manager.connectionState {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: manager.connectionState.isConnected ? .green.opacity(0.6) : .clear, radius: 3)
            }

            if case .disconnected = manager.connectionState {
                Text("PulseBar")
                    .font(.headline)
                Text("Idle")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.7))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
            } else {
                Text(manager.connectionState.statusText)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer()

            if manager.connectionState.isConnected {
                Button("Disconnect") {
                    manager.disconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if case .connecting = manager.connectionState {
                Button("Cancel") {
                    manager.disconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Live BPM Card

    private var liveBPMCard: some View {
        let activeColor = liveDisplay.zone?.color ?? .red

        return VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(activeColor)
                    .scaleEffect(pulseScale)
                    .shadow(color: activeColor.opacity(0.35), radius: 6, y: 1)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let bpm = liveDisplay.bpm {
                        Text("\(bpm)")
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.2), value: bpm)
                        Text("BPM")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("--")
                            .font(.system(size: 46, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                        Text("waiting...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if let zone = liveDisplay.zone {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(zone.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(zone.color.opacity(0.18))
                            .foregroundStyle(zone.color)
                            .clipShape(Capsule())

                        if let bpm = liveDisplay.bpm {
                            Text("\(Int(round(Double(bpm) / Double(manager.maxHR) * 100)))% max")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            VStack(spacing: 4) {
                ZoneProgressBar(activeZone: liveDisplay.zone, maxHR: manager.maxHR)

                if let zone = liveDisplay.zone {
                    HStack {
                        Text("\(zone.rawValue) zone")
                        Spacer()
                        Text("\(zone.bpmRange(maxHR: manager.maxHR)) BPM")
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            if manager.sensorContactDetected == false {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("No skin contact detected — tighten band")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.top, 2)
            }

            if let endDate = manager.sessionEndDate {
                Divider().opacity(0.5)
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Auto-disconnects at \(endDate, format: .dateTime.hour().minute())")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("+1h") {
                        manager.extendSession()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Extend auto-disconnect timer by 1 hour")
                }
            }
        }
        .padding(12)
        .surfaceCard(tint: liveDisplay.zone?.color)
    }

    // MARK: - Chart & Stats

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Live Trend", systemImage: "waveform.path.ecg")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if let hovered = hoveredSample {
                    HStack(spacing: 4) {
                        Text("\(hovered.bpm) BPM")
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                        Text("· \(hovered.timestamp, format: .dateTime.hour().minute().second())")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption2.monospacedDigit())
                    .transition(.opacity)
                } else if !manager.samples.isEmpty {
                    Button {
                        manager.clearHistory()
                    } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if manager.samples.count >= 2 {
                let minVal = max((manager.minBPM ?? 50) - 8, 30)
                let maxVal = (manager.maxBPM ?? 120) + 8
                let accent = liveDisplay.zone?.color ?? .red

                Chart {
                    ForEach(manager.samples) { sample in
                        AreaMark(
                            x: .value("Time", sample.timestamp),
                            yStart: .value("Base", minVal),
                            yEnd: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [accent.opacity(0.28), accent.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Time", sample.timestamp),
                            y: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                    }

                    if let hovered = hoveredSample {
                        RuleMark(x: .value("Time", hovered.timestamp))
                            .foregroundStyle(.secondary.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))

                        PointMark(
                            x: .value("Time", hovered.timestamp),
                            y: .value("BPM", hovered.bpm)
                        )
                        .foregroundStyle(.white)
                        .symbolSize(52)

                        PointMark(
                            x: .value("Time", hovered.timestamp),
                            y: .value("BPM", hovered.bpm)
                        )
                        .foregroundStyle(accent)
                        .symbolSize(26)
                    } else if let latest = manager.samples.last {
                        PointMark(
                            x: .value("Time", latest.timestamp),
                            y: .value("BPM", latest.bpm)
                        )
                        .foregroundStyle(accent)
                        .symbolSize(36)
                    }
                }
                .chartYScale(domain: minVal...maxVal)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) {
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(.secondary.opacity(0.25))
                        AxisValueLabel()
                            .font(.caption2.monospacedDigit())
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    let originX = geo[proxy.plotAreaFrame].origin.x
                                    let xPos = location.x - originX
                                    if let date: Date = proxy.value(atX: xPos) {
                                        hoveredSample = nearestSample(to: date)
                                    }
                                case .ended:
                                    hoveredSample = nil
                                }
                            }
                    }
                }
                .frame(height: 98)
                .padding(.top, 2)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.25))
                    Text("Collecting live heart rate data...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 96)
            }

            HStack(spacing: 0) {
                statBox(title: "Min", value: manager.minBPM, icon: "arrow.down", tint: .blue)
                Divider().frame(height: 26)
                statBox(title: "Avg", value: manager.avgBPM, icon: "waveform", tint: .secondary)
                Divider().frame(height: 26)
                statBox(title: "Max", value: manager.maxBPM, icon: "arrow.up", tint: .orange)
            }
            .padding(.vertical, 7)
            .surfaceCard(cornerRadius: 9)
        }
    }

    private func statBox(title: String, value: Int?, icon: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint.opacity(0.85))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(value.map(String.init) ?? "--")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Scanner / Idle

    private var scannerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if manager.connectionState == .unauthorized {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Bluetooth access is blocked", systemImage: "hand.raised.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Allow PulseBar in macOS Bluetooth Privacy Settings to connect to your heart rate monitor.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Bluetooth Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(tint: .orange)
            } else if manager.connectionState == .bluetoothOff {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.slash.fill")
                        .foregroundStyle(.red)
                    Text("Turn on Bluetooth in macOS System Settings to connect.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(tint: .red)
            } else {
                if let lastName = manager.lastDeviceName,
                   case .disconnected = manager.connectionState {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(Color.red.opacity(0.14))
                                    .frame(width: 34, height: 34)
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.red)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ready to connect")
                                    .font(.subheadline.weight(.semibold))
                                Text("Bluetooth stays idle until you start")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        Button {
                            manager.connectToLastDevice()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.horizontal.fill")
                                Text("Connect \(lastName)")
                                Spacer()
                                Text("1h session")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.white.opacity(0.2))
                                    .clipShape(Capsule())
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    .padding(12)
                    .surfaceCard()
                }

                HStack {
                    Button {
                        if case .scanning = manager.connectionState {
                            manager.stopScanning()
                        } else {
                            manager.startScanning()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if case .scanning = manager.connectionState {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                                Text("Stop Scan")
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                Text(manager.lastDeviceName == nil ? "Scan for HR Monitor" : "Scan Other Devices")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Toggle("All BLE", isOn: $manager.showAllBLEDevices)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Show all named Bluetooth devices, not just standard Heart Rate monitors")
                }

                if !manager.discoveredDevices.isEmpty {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(manager.discoveredDevices) { device in
                                deviceRow(device)
                            }
                        }
                    }
                    .frame(maxHeight: 164)
                } else if manager.hasScanned || manager.lastDeviceName == nil {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(manager.connectionState == .scanning ? "Searching nearby BLE devices..." : "No heart rate monitors found.")
                            .font(.caption.weight(.medium))
                        Text("Make sure heart rate broadcasting is enabled on your Fitbit Air or BLE sensor.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard(cornerRadius: 9)
                }
            }
        }
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        let isHovered = hoveredDeviceID == device.id

        return HStack(spacing: 10) {
            SignalBarsView(rssi: device.rssi)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(device.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if device.advertisesHRService {
                        Text("HR")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.18))
                            .foregroundStyle(.green)
                            .clipShape(Capsule())
                    }
                }
                Text("Signal: \(device.signalStrength)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Connect") {
                manager.connect(to: device)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(isHovered ? 0.14 : 0.06), lineWidth: 1)
        )
        .onHover { hovering in
            hoveredDeviceID = hovering ? device.id : nil
        }
    }

    // MARK: - Overlay Controls

    private var overlayControlsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: $overlay.isVisible.animation(.easeInOut(duration: 0.18))) {
                HStack(spacing: 6) {
                    Image(systemName: "pip.fill")
                        .foregroundStyle(overlay.isVisible ? Color.accentColor : .secondary)
                    Text("Floating Full-Screen Overlay")
                        .font(.subheadline)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if overlay.isVisible {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text("Opacity")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $overlay.opacity, in: 0.30...1.0)
                            .controlSize(.small)
                        Text("\(Int(round(overlay.opacity * 100)))%")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }

                    HStack {
                        Toggle("Zone badge", isOn: $overlay.showZoneBadge)
                            .toggleStyle(.checkbox)
                            .font(.caption)

                        Spacer()

                        Button("Reset Pos") {
                            overlay.resetPosition()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Toggle("Lock (click-through)", isOn: $overlay.isClickThrough)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Pass clicks through the overlay so it never blocks video controls")

                    if overlay.isClickThrough {
                        Text("Overlay is locked — uncheck to drag or reposition.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .surfaceCard()
    }

    // MARK: - Settings (Max HR)

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Max Heart Rate")
                        .font(.caption.weight(.semibold))
                    Text("Calibrates your 5 HR zones")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Stepper("\(manager.maxHR) BPM", value: $manager.maxHR, in: 120...230, step: 1)
                    .font(.caption.monospacedDigit())
                    .controlSize(.small)
            }

            VStack(spacing: 4) {
                ForEach(HeartRateZone.allCases, id: \.self) { zone in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(zone.color)
                            .frame(width: 6, height: 6)
                        Text(zone.rawValue)
                            .font(.caption2.weight(.medium))
                        Spacer()
                        Text("\(zone.bpmRange(maxHR: manager.maxHR)) BPM")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .surfaceCard()
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
                .font(.caption)
                .foregroundStyle(.secondary)
                .onChange(of: launchAtLogin) { enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        launchAtLogin = (SMAppService.mainApp.status == .enabled)
                    }
                }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(showSettings ? Color.accentColor : .primary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Heart rate zone settings")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("q")
        }
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch manager.connectionState {
        case .connected: return .green
        case .scanning, .connecting: return .orange
        case .bluetoothOff, .unauthorized, .unsupported: return .red
        case .disconnected: return .gray
        }
    }

    private func nearestSample(to date: Date) -> HeartRateSample? {
        manager.samples.min {
            abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
        }
    }
}
