import Foundation
import SwiftUI

struct HeartRateSample: Identifiable, Equatable {
    let id: TimeInterval
    let timestamp: Date
    let bpm: Int

    init(timestamp: Date, bpm: Int) {
        self.id = timestamp.timeIntervalSinceReferenceDate
        self.timestamp = timestamp
        self.bpm = bpm
    }
}

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let advertisesHRService: Bool

    var signalStrength: String {
        switch rssi {
        case -55...0: return "Strong"
        case -75 ..< -55: return "Good"
        default: return "Weak"
        }
    }
}

enum ConnectionState: Equatable {
    case bluetoothOff
    case unauthorized
    case unsupported
    case disconnected
    case scanning
    case connecting(String)
    case connected(String)

    var statusText: String {
        switch self {
        case .bluetoothOff: return "Bluetooth is Off"
        case .unauthorized: return "Bluetooth Permission Required"
        case .unsupported: return "Bluetooth Unsupported"
        case .disconnected: return "Disconnected"
        case .scanning: return "Scanning..."
        case .connecting(let name): return "Connecting to \(name)..."
        case .connected(let name): return name
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

enum HeartRateZone: String, Equatable, CaseIterable {
    case resting = "Resting"
    case warmup = "Warm-up"
    case fatBurn = "Fat Burn"
    case cardio = "Cardio"
    case peak = "Peak"

    static func forBPM(_ bpm: Int, maxHR: Int = 190) -> HeartRateZone {
        let pct = Double(bpm) / Double(max(maxHR, 100))
        switch pct {
        case ..<0.50: return .resting
        case 0.50..<0.60: return .warmup
        case 0.60..<0.70: return .fatBurn
        case 0.70..<0.85: return .cardio
        default: return .peak
        }
    }

    var color: Color {
        switch self {
        case .resting: return .blue
        case .warmup: return .teal
        case .fatBurn: return .green
        case .cardio: return .orange
        case .peak: return .red
        }
    }

    func bpmRange(maxHR: Int) -> String {
        let m = Double(max(maxHR, 100))
        let warmupMin = Int(ceil(m * 0.50))
        let fatBurnMin = Int(ceil(m * 0.60))
        let cardioMin = Int(ceil(m * 0.70))
        let peakMin = Int(ceil(m * 0.85))

        switch self {
        case .resting: return "< \(warmupMin)"
        case .warmup:  return "\(warmupMin)–\(fatBurnMin - 1)"
        case .fatBurn: return "\(fatBurnMin)–\(cardioMin - 1)"
        case .cardio:  return "\(cardioMin)–\(peakMin - 1)"
        case .peak:    return "\(peakMin)+"
        }
    }
}
