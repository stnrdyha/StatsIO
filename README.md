# StatsIO
A lightweight, native macOS menu bar utility built for Apple Silicon (tested on MacBook Air M1 8GB) to monitor network speed, CPU/GPU usage & temperature, and battery/charger power in real time.

<img width="253" height="445" alt="image" src="https://github.com/user-attachments/assets/eda17414-9329-4c5a-8028-e700327a8187" />
<img width="245" height="445" alt="image" src="https://github.com/user-attachments/assets/5b7a25ce-a30d-4d11-884e-54e63a120ed3" />
<img width="352" height="445" alt="image" src="https://github.com/user-attachments/assets/6e87d70e-be47-4106-ab56-467420a3dc5c" />


## Features

- **Compact Vertical Menu Bar Layout:** Displays metrics in a clean 2-row layout per module using template `NSImage` rendering with fixed widths and locked columns so items never shift when values change:
  - **Network:** Upload (`↑`) above Download (`↓`)
  - **System:** CPU above GPU (utilization `%` and temperature `°C`)
  - **Power:** Battery percentage above charger/battery wattage (`W`)
- **Adaptive Appearance:** Automatically adapts to macOS Light and Dark Mode using native template images and monospaced digits.
- **Independent Popovers:** Click any menu bar item to inspect detailed stats for that specific module.
- **Centralized Settings Window:**
  - Toggle visibility for Network, System, and Power items independently
  - Optional power display when connected to a charger
  - Instant language switching (English / Indonesian)
  - **Launch at Login** support
- **Read-Only Hardware Monitoring:** Safely reads telemetry via IOKit (`AppleSmartBattery`) without modifying SMC settings or interfering with macOS Optimized Battery Charging.
- **Custom SF Symbol App Icon:** Programmatically rendered macOS squircle icon combining `cpu` and `bolt.fill`.

## Requirements

- macOS 13.0 or later (Apple Silicon recommended; built and tested on MacBook Air M1 8GB)
- Xcode 15 or later

## Download & Install
1. Download the latest `StatsIO.zip` from [GitHub Releases](https://github.com/stnrdyha/StatsIO/releases/tag/StatsIO).
2. Unzip and drag **`StatsIO.app`** into **`/Applications`**.
3. If macOS blocks the first launch, right-click **`StatsIO.app` → Open**, or run:
   ```bash
   xattr -cr /Applications/StatsIO.app
   ```
4. *(Optional)* Add it under **System Settings → General → Login Items & Extensions → Open at Login**.


## Building from Source

1. Clone this repository:
   ```bash
   git clone https://github.com/stnrdyha/StatsIO.git
   cd StatsIO
   ```
2. Open the project in Xcode:
   ```bash
   open StatsIO.xcodeproj
   ```
3. Select the **StatsIO** scheme and press **`⌘R`** to build and run.
4. For everyday use and testing **Launch at Login**, archive/build the Release version and move `StatsIO.app` to `/Applications`.

## License

This project is open source and available for personal and educational use. Feel free to fork and customize it for your own Mac setup.
