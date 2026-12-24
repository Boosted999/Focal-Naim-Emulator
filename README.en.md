[한국어](README.md) | **English** | [日本語](README.ja.md) | [Français](README.fr.md) | [Deutsch](README.de.md)

# Focal & Naim Portable (Bathys OG PC Control)

> [!WARNING]
> **Beta Release (`v0.1.2 Beta`)**
> - **Unofficial tool · Disclaimer**: Independent unofficial project not affiliated with Focal or Naim, provided **AS-IS** with no warranty. You are solely responsible for any device or warranty issues arising from use (use at your own risk).
> - **Avoid rapid button mashing**: Because commands travel through the Android Emulator + BLE relay and wait for Bathys round-trip confirmation (write → ack → state refresh), there is slight input latency. **Avoid rapidly mashing LED / ANC / EQ buttons — wait ~0.5–1 second between taps.**
> - **Recommended Bluetooth setup**: **Bluetooth 5.0+** recommended. If using a compact USB Bluetooth dongle (e.g. Realtek RTL8761B), plug it into a **front USB 2.0 (black) port** to avoid USB 3.0 2.4GHz interference.

Use the official **Focal & Naim** Android app on Windows to control your physical **Focal Bathys (OG)** over your PC's standard Windows Bluetooth (built-in or generic USB BT adapter, BLE) — **no WinUSB driver swap or emulator-dedicated passthrough dongle required**.

- **Keep BTD 600 / PC audio uninterrupted**: Control battery readout, active codec (`aptX Adaptive`), 5-band EQ, ANC modes, LED, and Mimi Sound Personalization without Classic Bluetooth multipoint crackling.
- **100% self-contained in one folder**: Every runtime (Temurin JRE 21, Python 3.13, Android SDK/Emulator, AVD) installs strictly inside `.runtime\`. Nothing is written to the Windows Registry or **Apps & Features / Add or Remove Programs**.
- **Hardware safety guard**: Firmware update (DFU `0x0640`–`0x064F`) write commands are blocked at the relay to prevent accidental bricking. **Always perform firmware updates from the official mobile app.**

---

## Requirements
- **Windows 10 / 11 (64-bit)**
- **English/ASCII-only install path** (e.g., `C:\FocalNaim` or `D:\FocalNaim` — non-ASCII folder names or usernames can break the Android Emulator)
- **Windows Hypervisor Platform (WHPX)** enabled and BIOS virtualization (`Intel VT-x` / `AMD-V`) ON
- **Standard Windows Bluetooth adapter** (built-in or generic USB BT dongle — audio-only dongles like the Sennheiser BTD 600 appear as a USB sound card, not a Windows Bluetooth adapter, so a separate standard Bluetooth radio is required)
- ~**8–10 GB** free disk space

---

## Quick Start (3 Steps)

1. **Extract to an English-only path (e.g., `C:\FocalNaim`) and double-click `Setup-FirstTime.cmd` (one-time setup)**
   - If run from a non-ASCII path, setup stops early with instructions to move the folder first.
   - Downloads and installs portable Temurin JRE 21, Python 3.13 (`bumble` & `bleak`), Android SDK/Emulator, portable `scrcpy` (stutter-free WASAPI audio forwarding), and a clean Android 35 Google Play AVD into `.runtime\`.
   - Takes roughly **2–5 minutes** depending on internet speed (temporary download archives are automatically deleted when finished).
   - Creates **`Focal & Naim`** shortcuts on both your Desktop and inside the folder.
2. **Launch the `Focal & Naim` shortcut**
   - **Prepare Bathys BEFORE launching**: Switch Bathys to **ON (Bluetooth mode)** first (Bluetooth is off in USB-DAC mode), and temporarily turn off phone Bluetooth or close the mobile Focal & Naim app so the phone isn't holding the single BLE slot. *(Turning Bathys on mid-launch may miss the initial discovery window and fail to connect.)*
   - On first run (when the official app isn't installed yet), the emulator automatically opens the official **Focal & Naim** page on Google Play.
   - *Note*: Windows Firewall may show an alert for `adb.exe` on first launch. It only communicates over local loopback (`127.0.0.1:5038`), so clicking either **Allow** or **Cancel** works fine.
3. **Google Play sign-in, install, and one-time app onboarding**
   - On first run (while the app is not installed yet), a **floating first-run mini-guide** opens beside the emulator so you can follow along. *(It stops appearing automatically once installed.)*
   - ① Sign in to Google Play, then search for and install the official **`Focal & Naim`** app.
   - ② Open the app once, accept the **terms and Nearby Devices (Bluetooth) permission**, and select **`[Skip]` / `[Use Existing Products]`** to reach the main screen.
   - ③ Close the emulator window (`X`) and relaunch the Desktop **`Focal & Naim`** shortcut. From the next launch onward, Android boot, BLE connection, and app launch all run automatically.

---

## Usage Tips · Moving · Uninstalling
- **Quit cleanly**: Just close the Android Emulator window — the background Bluetooth relay and ADB server shut down automatically.
- **Move folder**: Close the emulator, move the entire folder (including `.runtime\`), and run **`Setup-Shortcut.cmd`** once to refresh the shortcuts.
- **Complete uninstall**: Delete this folder and the Desktop `Focal & Naim` shortcut. No registry entries or leftover files remain.
- **Automatic retry & diagnostic dialog**: On startup or BLE communication failure, the launcher automatically retries once. If it still fails, a localized (KO/EN/JA/FR/DE) diagnostic window appears with the detected cause, **Recommended Actions**, detailed logs, and a **Retry** button.

---

## Notes
- Unofficial personal project provided **AS-IS** with no warranty.
- **Verified device**: Currently tested and verified **only on Focal Bathys (OG)**. Other Focal / Naim products (e.g., Bathys MG, Mu-so, Uniti) have **not** been tested and compatibility is not guaranteed.
- After signing in, `.runtime\avd` contains your personal Google Play / Mimi login data — **never share a configured folder.** Share only the clean distribution files.
- **Mimi Sound Personalization**: Portable `scrcpy` (invisible background WASAPI) audio forwarding enables stutter-free Mimi demo playback and hearing tests on PC, with Android touch click sounds disabled and media volume locked at `15/15 (0 dB)` so Windows (BTD 600) and Bathys volume control it naturally. However, because the emulated app cannot read the Windows volume slider directly, keep Windows volume at a comfortable everyday listening level if running a hearing test on PC. For the most accurate factory-calibrated hearing profile, running the test once on the official mobile app and loading it on PC is recommended.
- **EQ preset storage**: The **currently active 5-band EQ** is stored on the Bathys headphone itself and loads automatically on PC. However, **named user EQ preset lists** are stored locally inside each device's app storage (phone vs. PC) and do not sync automatically — recreate any named presets you need inside the PC app.
- **Single BLE connection limit**: The physical Bathys allows only one active BLE (GATT) connection at a time. If the official Focal & Naim mobile app is connected simultaneously, PC connection may fail — close the phone app or briefly disable phone Bluetooth while controlling from PC.
- **Firmware updates (DFU) blocked**: To protect your headphones, firmware write opcodes (`0x0640`–`0x064F`) are intentionally blocked in the relay. Always perform firmware updates using the official mobile app.
- **License & Trademarks**: The scripts and code in this repository are distributed under the [MIT License](LICENSE). Third-party open-source tools downloaded during setup (`scrcpy`, `Bumble`, `Bleak`) are governed by their respective licenses. **Focal**, **Naim**, **Bathys**, and **Mimi** trademarks, official apps, and icons belong to their respective owners.
