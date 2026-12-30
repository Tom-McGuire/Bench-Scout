# Bench Scout — iPerf3 GUI for Windows, macOS, and Linux

Tracking down slow LAN file transfers, video-call stutter, UDP jitter, or bufferbloat under load shouldn't mean memorizing `iperf3` flags, spinning up remote CLI servers by hand, or losing track of before-and-after cabling runs in terminal scrollback. **Bench Scout** (`bench_scout`) is a fast, native desktop **iPerf3 GUI for Windows, macOS, and Linux** that lets you saturate local links, **test bufferbloat on LAN (Windows, macOS, Linux)**, **measure UDP jitter and packet loss**, and compare historical runs side by side—all from one dark-mode workstation.

> **Quick Links:**
> - **Desktop Installer / Suite Hub:** [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher) ([Launcher Releases](https://github.com/Tom-McGuire/Net-App-Launcher/releases))
> - **Direct Downloads:** [**Bench-Scout Releases**](https://github.com/Tom-McGuire/Bench-Scout/releases) (Windows, macOS, Linux)
> - **Illustrated Guide:** [`USER_MANUAL.pdf`](USER_MANUAL.pdf)

---

## Live Telemetry & Historical Comparison

![Bench Scout live throughput gauge, bufferbloat delta, and historical comparison matrix](docs/images/bench-scout-results.png)

### Live Throughput Ramp (5-Second Preview)

![Bench Scout 5-second live throughput gauge and sparkline ramp](docs/images/bench-scout-live-ramp.gif)

---

## Download & Install

### Option 1: Install via Scout Launcher (Recommended)
Use [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher) ([Releases](https://github.com/Tom-McGuire/Net-App-Launcher/releases)) to install, update, and launch **Bench Scout** alongside the rest of the Network Suite with shared NIC selection and theme sync.

### Option 2: Direct Standalone Download
Grab the latest platform archive from [**Bench-Scout Releases**](https://github.com/Tom-McGuire/Bench-Scout/releases):
- **Windows (x64):** `Bench-Scout_windows_x64.zip`
- **macOS (Universal):** `Bench-Scout_macos.zip`
- **Linux (x64):** `Bench-Scout_linux_x64.tar.gz`

### Dependency: `iperf3` (Optional — Demo Mode Included)
Live network benchmarks require **`iperf3`** on your system `PATH` (or configured via Settings). Bench Scout also includes a built-in **simulation / demo mode** so you can explore the full UI and guided walkthrough without installing `iperf3`.

| OS | Install Command |
| :--- | :--- |
| **Windows (winget)** | `winget install -e --id ar51an.iPerf3` |
| **Windows (Chocolatey)** | `choco install iperf3` |
| **macOS (Homebrew)** | `brew install iperf3` |
| **Ubuntu / Debian** | `sudo apt install iperf3` |
| **Fedora / RHEL** | `sudo dnf install iperf3` |
| **Arch Linux** | `sudo pacman -S iperf3` |

---

## Key Features

### 1. Test Bufferbloat on LAN & Saturate Links (Client Workspace)
- **Automated Bufferbloat Measurement**: Pings the target host before saturation ($RTT_{idle}$) and during full load ($RTT_{loaded}$) to calculate the bufferbloat delta ($RTT_{loaded} - RTT_{idle}$).
- **Measure UDP Jitter & Packet Loss**: Switch between TCP throughput and UDP datagram testing with live jitter (ms), lost datagrams, and loss percentage telemetry.
- **Multi-Stream, Reverse & Bidirectional**: Configure parallel streams (`-P`), reverse (`-R`), or bidirectional (`--bidir`) flows plus one-click presets (*1G Full-Duplex*, *UDP Jitter Check*, *Bufferbloat Test*).
- **Hardware NIC Binding**: Bind tests to a specific physical or virtual adapter (10GbE SFP+, 2.5GbE, Wi-Fi 6E) directly from the top bar.
- **Live Telemetry**: Real-time throughput gauge, 60-sample area sparkline, instant/average/peak bitrates, total bytes, and TCP retransmits.

### 2. Integrated iPerf3 Server Daemon
- **1-Click Local Server**: Launch an embedded `iperf3 -s` daemon right inside Bench Scout to accept incoming tests from any LAN client or remote `iperf3` host.
- **NIC Binding & One-Off Mode**: Bind to any adapter or `0.0.0.0`, view live server console logs, and automatically clean up the listener process on app exit.

### 3. Automatic LAN Node Discovery
- **UDP Broadcast Beaconing**: Discovers other active **Bench Scout** instances on the local subnet over UDP port `52010` for 1-click target selection.

### 4. Historical Run Matrix & Exports
- **Local SQLite History**: Every run, interval sample, and raw output is stored locally.
- **Side-by-Side Comparison Matrix**: Select multiple runs (e.g., before/after Cat6A vs. Wi-Fi 6 or QoS tuning) to compare throughput, jitter, retransmits, and bufferbloat deltas.
- **CSV & JSON Exports**: Export RFC-compliant CSV spreadsheets or full JSON run manifests.

### 5. Headless CLI Worker (`bench_scout_cli`) & Control Server
- Each release bundles **`bench_scout_cli`** for scripted benchmarks (`run`, `server start|stop`, `serve`, `history list`, `adapters`, `gui status|results|shutdown`) and exposes `SuiteControlServer` on loopback port `44110` for `scout bench` and MCP automation.

---

## ⚠️ Note on Windows / macOS Security Prompts

These tools are free and independent projects and are not yet code-signed with commercial certificates:

- **Windows**: If SmartScreen appears, click **"More info"** → **"Run anyway"**.
- **macOS**: Right-click `Bench Scout.app`, select **Open**, and confirm the prompt (or run `xattr -c "Bench Scout.app"` in Terminal).

---

## Building from Source

### Prerequisites
- [Flutter SDK](https://flutter.dev/docs/get-started/install) (3.24+ recommended)
- Desktop build toolchain:
  - **Windows**: Visual Studio 2022 with "Desktop development with C++"
  - **macOS**: Xcode & Command Line Tools
  - **Linux**: `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `libsqlite3-dev`
- `iperf3` (optional for live testing; demo mode works out of the box)

### Run & Test
```bash
flutter pub get
flutter run -d windows    # Or macos / linux
flutter test
```

### Build Desktop App & CLI Worker
```bash
# Desktop GUI
flutter build windows --release   # Or macos / linux

# Pure-Dart CLI worker
dart build cli --target=bin/bench_scout_cli.dart -o build/cli
```

---

## Design System & Companion Suite

Styled to match the shared dark/light UI design language across the Network Suite companion tools (**Service Scout**, **Multicast Scout**, **Syslog Scout**, **TShark Interface**):
- Background: `#141414` (Deep Charcoal)
- Card Surfaces: `#1E1E1E` / High: `#252526` / Highest: `#2D2D2D`
- Accents: Electric Blue `#2979FF` / Cyan `#00E5FF` / Emerald `#00E676`
- Typography: Roboto with JetBrains Mono / Consolas for network metrics and CLI syntax.
