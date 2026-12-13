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
            }

            Divider()
            footerSection
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            manager.setPopoverOpen(true)
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
        .onDisappear {
            manager.setPopoverOpen(false)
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
            }

            Text(manager.connectionState.statusText)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)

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
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(liveDisplay.zone?.color ?? .red)

                if let bpm = liveDisplay.bpm {
                    Text("\(bpm)")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.2), value: bpm)
                    Text("BPM")
                        .font(.title3)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                } else {
                    Text("--")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("waiting...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let zone = liveDisplay.zone {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(zone.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(zone.color.opacity(0.18))
                            .foregroundStyle(zone.color)
                            .clipShape(Capsule())

                        if let bpm = liveDisplay.bpm {
                            Text("\(Int(round(Double(bpm) / Double(manager.maxHR) * 100)))% max")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // 5-segment Heart Rate Zone bar
            HStack(spacing: 3) {
                ForEach(HeartRateZone.allCases, id: \.self) { zone in
                    let isActive = liveDisplay.zone == zone
                    Capsule()
                        .fill(zone.color.opacity(isActive ? 1.0 : 0.22))
                        .frame(height: isActive ? 5 : 3.5)
                        .animation(.easeInOut(duration: 0.2), value: liveDisplay.zone)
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
            }

            if let endDate = manager.sessionEndDate {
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
        .background(.quaternary.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Chart & Stats

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live Trend")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !manager.samples.isEmpty {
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

                Chart(manager.samples) { sample in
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
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                }
                .chartYScale(domain: minVal...maxVal)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3))
                }
                .frame(height: 92)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.3))
                    Text("Collecting live heart rate data...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 92)
            }

            HStack(spacing: 0) {
                statBox(title: "Min", value: manager.minBPM)
                Divider().frame(height: 24)
                statBox(title: "Avg", value: manager.avgBPM)
                Divider().frame(height: 24)
                statBox(title: "Max", value: manager.maxBPM)
            }
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func statBox(title: String, value: Int?) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value.map(String.init) ?? "--")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Scanner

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
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if manager.connectionState == .bluetoothOff {
                Label("Turn on Bluetooth in macOS System Settings to connect.", systemImage: "bolt.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                if let lastName = manager.lastDeviceName,
                   case .disconnected = manager.connectionState {
                    Button {
                        manager.connectToLastDevice()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.horizontal.fill")
                            Text("Connect \(lastName)")
                            Spacer()
                            Text("1h")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.2))
                                .clipShape(Capsule())
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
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
                    .frame(maxHeight: 160)
                } else if manager.hasScanned || manager.lastDeviceName == nil {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(manager.connectionState == .scanning ? "Searching nearby BLE devices..." : "No heart rate monitors found.")
                            .font(.caption.weight(.medium))
                        Text("Make sure heart rate broadcasting is enabled on your Fitbit Air or BLE sensor.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Label(device.signalStrength, systemImage: signalIcon(for: device.rssi))
                    if device.advertisesHRService {
                        Text("• HR")
                            .foregroundStyle(.green)
                    }
                }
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
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Overlay Controls

    private var overlayControlsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $overlay.isVisible) {
                HStack(spacing: 6) {
                    Image(systemName: "pip.fill")
                        .foregroundStyle(.secondary)
                    Text("Floating Full-Screen Overlay")
                        .font(.subheadline)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if overlay.isVisible {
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
                .padding(.leading, 2)

                HStack {
                    Toggle("Lock (click-through)", isOn: $overlay.isClickThrough)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Pass clicks through the overlay so it never blocks video controls")

                    Spacer()

                    Button("Reset Pos") {
                        overlay.resetPosition()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Settings (Max HR)

    private var settingsSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Max Heart Rate")
                    .font(.caption.weight(.medium))
                Text("Used for HR zone calculation")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Stepper("\(manager.maxHR) BPM", value: $manager.maxHR, in: 120...230, step: 1)
                .font(.caption.monospacedDigit())
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                withAnimation(.easeInOut(duration: 0.15)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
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

    private func signalIcon(for rssi: Int) -> String {
        switch rssi {
        case -55...0: return "wifi"
        case -75 ..< -55: return "wifi"
        default: return "wifi.exclamationmark"
        }
    }
}
