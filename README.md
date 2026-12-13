<p align="center">
  <img src="Resources/AppIcon.png" alt="PulseBar Icon" width="128" height="128" />
</p>

<h1 align="center">PulseBar</h1>

<p align="center">
  <strong>Live Bluetooth heart rate in your macOS menu bar &amp; full-screen HUD.</strong><br />
  Built with native SwiftUI + CoreBluetooth for <strong>Google Fitbit Air</strong> and any standard BLE Heart Rate monitor (<code>0x180D</code>).
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13.0%2B-black?logo=apple" alt="macOS 13.0+" />
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9" />
  <img src="https://img.shields.io/badge/Bluetooth-BLE%200x180D-0082FC?logo=bluetooth&logoColor=white" alt="BLE 0x180D" />
  <img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License" />
</p>

---

## Preview

<table>
  <tr>
    <td align="center" width="42%">
      <img src="docs/preview-popover.jpg" alt="PulseBar Menu Bar Popover" width="100%" /><br />
      <sub><em>Menu bar BPM, live trend sparkline, HR zone &amp; overlay controls (simulated preview)</em></sub>
    </td>
    <td align="center" width="58%">
      <img src="docs/preview-overlay.jpg" alt="PulseBar Floating Full-Screen Overlay" width="100%" /><br />
      <sub><em>Click-through floating HUD overlay over full-screen workouts &amp; video (simulated preview)</em></sub>
    </td>
  </tr>
</table>

---

## Features

- **Live Menu Bar BPM** — Displays your real-time heart rate (`♥ 128`) directly in the macOS menu bar, collapsing to a clean heart icon (`♡`) when disconnected or while the floating overlay is active.
- **Real-Time Sparkline & Stats** — Smooth Swift Charts trend graph with O(1) session **Min / Avg / Max** tracking.
- **Heart Rate Zones** — Automatic zone color & badge (**Resting**, **Warm-up**, **Fat Burn**, **Cardio**, **Peak**).
- **Floating Full-Screen Overlay** — Always-on-top translucent HUD pill that stays visible over full-screen apps and videos, with adjustable opacity, draggable position, and **click-through lock** mode.
- **Battery- & Sleep-Safe BLE**
  - Stays completely idle on launch until you manually click **Connect** or **Scan**.
  - **1-hour auto-disconnect** session timer so Bluetooth never stays open indefinitely.
  - **20-second connect & scan timeouts** so CoreBluetooth never hangs in the background.
  - **Automatic disconnect on macOS sleep** (`willSleepNotification`) to prevent `bluetooth-pcie` wake loops.
- **One-Click Reconnect** — Remembers your last heart rate monitor for instant manual reconnection.
- **Zero External Dependencies** — Pure SwiftUI, Swift Charts, AppKit, and CoreBluetooth.

---

## Compatible Devices

Works with any Bluetooth Low Energy device that broadcasts the standard Bluetooth SIG **Heart Rate Service (`0x180D`)** and **Heart Rate Measurement (`0x2A37`)**, including:

- **Google Fitbit Air** (via Heart Rate Sharing)
- **Polar** (H10, H9, Verity Sense, OH1)
- **Garmin** (HRM-Pro, HRM-Dual, watches in Broadcast HR mode)
- **Wahoo** (TICKR, TICKR X)
- Any other standard BLE heart rate strap or wearable

### Enabling Heart Rate Broadcast on Google Fitbit Air
1. Open the **Google Health** app on your phone.
2. Select your connected **Fitbit Air** device settings.
3. Open **Share heart rate** and enable broadcasting.

---

## Download

Grab the latest pre-built **Universal macOS app** (Apple Silicon & Intel, macOS 13+) from [GitHub Releases](https://github.com/gmkanat/pulsebar/releases/latest):

1. Download **`PulseBar-<version>-macOS-universal.zip`** and unzip it.
2. Move **`FitbitHR.app`** to **`/Applications`**.
3. **First launch:** Because releases are ad-hoc signed (open-source, no paid Apple Developer cert), macOS Gatekeeper may warn on first open. Click **Open Anyway** in **System Settings → Privacy & Security**, or run:
   ```bash
   xattr -cr /Applications/FitbitHR.app
   ```
4. Click **Allow** when prompted for Bluetooth access.

---

## Build from Source

Requires **macOS 13 (Ventura) or later** and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/gmkanat/pulsebar.git
cd pulsebar
git clone https://github.com/gmkanat/pulsebar.git
cd pulsebar
chmod +x build_app.sh
./build_app.sh
open FitbitHR.app
```

When prompted by macOS, click **Allow** to grant Bluetooth access (or enable it under **System Settings → Privacy & Security → Bluetooth**).

### Optional: Install to Applications
```bash
cp -R FitbitHR.app /Applications/
```

---

## Project Structure

```text
.
├── Package.swift                           # SwiftPM manifest (macOS 13+, zero dependencies)
├── build_app.sh                            # Release build, .app bundle & ad-hoc signing script
├── Resources/
│   ├── Info.plist                          # App metadata & Bluetooth privacy descriptions
│   ├── AppIcon.png                         # 1024x1024 source app icon
│   └── AppIcon.icns                        # Compiled macOS icon bundle
├── docs/
│   ├── preview-popover.jpg                 # Simulated popover preview
│   └── preview-overlay.jpg                 # Simulated full-screen HUD preview
└── Sources/FitbitHR/
    ├── FitbitHRApp.swift                   # MenuBarExtra entry point & lightweight label
    ├── HeartRateManager.swift              # CoreBluetooth central, 1h session timer & sleep handling
    ├── HeartRateModels.swift               # Samples, connection states & HR zones
    ├── PopoverView.swift                   # SwiftUI popover UI, chart & scanner
    └── OverlayWindowController.swift       # Floating full-screen click-through NSPanel HUD
```

---

## Troubleshooting

- **Device doesn't appear in the scan list?**
  - Confirm heart rate broadcasting is enabled on your wearable or companion app.
  - Check the **All BLE** box in the popover if your band doesn't include `0x180D` in its initial advertising packet.
  - Some wearables only broadcast heart rate while an active workout is running.
- **Mac waking from sleep due to Bluetooth?**
  - PulseBar disconnects automatically on system sleep and after 1 hour. If you previously bonded your band in **System Settings → Bluetooth**, try forgetting it there so macOS `bluetoothd` doesn't respond to idle BLE advertisements while the lid is closed.

---

## License

MIT — see [LICENSE](LICENSE) for details.
