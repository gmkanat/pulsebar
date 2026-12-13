import SwiftUI
import Charts
import AppKit
import ServiceManagement

struct PopoverView: View {
    @ObservedObject var manager: HeartRateManager
    @ObservedObject var liveDisplay: LiveDisplayState
    @ObservedObject var overlay: OverlayWindowController

    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)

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
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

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
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(liveDisplay.zone?.color ?? .red)

                if let bpm = liveDisplay.bpm {
                    Text("\(bpm)")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("BPM")
                        .font(.title3)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                } else {
                    Text("--")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("waiting...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let zone = liveDisplay.zone {
                    Text(zone.rawValue)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(zone.color.opacity(0.16))
                        .foregroundStyle(zone.color)
                        .clipShape(Capsule())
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

            if let endDate = manager.sessionEndDate, !manager.isDemoMode {
                HStack(spacing: 5) {
                    Image(systemName: "timer")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Auto-disconnects at \(endDate, format: .dateTime.hour().minute())")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
                    Button("Reset") {
                        manager.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                .frame(height: 95)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.quaternary.opacity(0.3))
                    Text("Collecting live heart rate data...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 95)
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
            .clipShape(RoundedRectangle(cornerRadius: 8))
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
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS blocked Bluetooth access for FitbitHR.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Bluetooth Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if manager.connectionState == .bluetoothOff {
                Text("Turn on Bluetooth in macOS System Settings to connect to your Fitbit Air.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                if let lastName = manager.lastDeviceName,
                   case .disconnected = manager.connectionState {
                    Button {
                        manager.connectToLastDevice()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.horizontal.fill")
                            Text("Connect \(lastName) (1h)")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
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
                                Text("Stop Scan")
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                Text("Scan for Fitbit Air")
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

                if manager.discoveredDevices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No heart rate monitors found yet.")
                            .font(.caption.weight(.medium))
                        Text("On your phone: open Google Health → Fitbit Air → Share heart rate → enable broadcasting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(manager.discoveredDevices) { device in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.name)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text("Signal: \(device.signalStrength)")
                                            if device.advertisesHRService {
                                                Text("• HR Profile")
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
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(.quaternary.opacity(0.4))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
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
                .padding(.leading, 4)

                HStack {
                    Toggle("Lock (click-through)", isOn: $overlay.isClickThrough)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help("Pass clicks through the overlay so it never blocks video controls")

                    Spacer()

                    Button("Reset pos") {
                        overlay.resetPosition()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Footer

    private var footerSection: some View {
        VStack(spacing: 8) {
            HStack {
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
            }

            HStack {
                Button {
                    manager.toggleDemoMode()
                } label: {
                    Label(
                        manager.isDemoMode ? "Stop Demo" : "Demo Mode",
                        systemImage: manager.isDemoMode ? "stop.circle" : "waveform.path.ecg"
                    )
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(manager.isDemoMode ? .orange : .secondary)

                Spacer()

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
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
}
