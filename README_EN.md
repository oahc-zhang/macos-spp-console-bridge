# SPP Console Bridge for macOS

<p align="center">
  <img src="assets/AppIcon.png" width="180" alt="SPP Console Bridge serial bridge app icon">
</p>

<p align="center">
  Fix unreliable Bluetooth serial console reconnects on macOS
</p>

English | [中文](README.md)

## When do you need it?

This utility may help if you use a **Mac with an RS232 Bluetooth serial adapter** to manage switches, routers, or firewalls and see any of these symptoms:

- A Bluetooth Classic SPP adapter works immediately after its first pairing.
- The console cannot reconnect after SecureCRT disconnects, the Mac sleeps, or the adapter is power-cycled.
- A terminal application can open the macOS `/dev/cu.*` Bluetooth serial port, but the device remains disconnected or no console data is received.
- The connection works again only after removing the Bluetooth device from macOS and pairing it again.
- The same wireless console reconnects normally on Windows but fails on a newer macOS release or an Apple Silicon Mac.

SPP Console Bridge bypasses the macOS virtual Bluetooth serial port that can become stuck. It opens the **Bluetooth Classic RFCOMM** connection directly and exposes the console byte stream through a localhost-only **Raw TCP** port. SecureCRT, `nc`, and any other Raw TCP terminal client can connect to it.

The utility has been verified with the WAVARCL `WF610A(SPP)`, but it is not tied to that model and can select any paired Bluetooth Classic SPP/RFCOMM serial device.

## Download and install

1. Open the [latest release](https://github.com/oahc-zhang/macos-spp-console-bridge/releases/latest) and download `SPP-Console-Bridge-v0.1.0-macOS.zip`.
2. Extract the ZIP and move `SPP Console Bridge.app` to the Applications folder.
3. The current release is ad-hoc signed and not notarized with an Apple Developer ID. On first launch, right-click the App in Finder and choose **Open**. If macOS still blocks it, approve it under **System Settings → Privacy & Security**.

You can also [build it from source](#build).

## Screenshot

<p align="center">
  <img src="assets/screenshot-main.jpg" width="900" alt="SPP Console Bridge running on macOS">
</p>

<p align="center">
  Connected to a Bluetooth Classic SPP adapter and listening on a localhost Raw TCP port
</p>

## Features

- Select any paired Bluetooth device; no hard-coded device address.
- Configurable RFCOMM channel, baud rate, and localhost TCP port.
- Automatic reconnect after adapter power cycles, RFCOMM disconnects, and Mac wake.
- Saved configuration with optional auto-start.
- Listens only on `127.0.0.1`.
- Never logs console payload data.
- Rotates logs at 1 MiB and keeps three archives.
- Universal arm64 and x86_64 binary.
- A dedicated app icon based on a generic serial connector, with generated multi-size ICNS resources.

## Quick start

1. Pair the SPP adapter in macOS System Settings.
2. Open `SPP Console Bridge.app` and allow Bluetooth access.
3. Select the adapter and configure its RFCOMM channel, baud rate, and TCP port.
4. Click `Start bridge` and wait for `Bluetooth: connected`.
5. Connect with any terminal client that supports Raw TCP:

   - Host: `127.0.0.1`
   - Port: `2610` by default

Only one local terminal client is retained. Do not open the generated macOS `/dev/cu.*` serial session at the same time.

## Build

```zsh
git clone https://github.com/oahc-zhang/macos-spp-console-bridge.git
cd macos-spp-console-bridge
zsh ./build.sh
```

The output is an ad-hoc signed, non-notarized application. A downloaded build may require Finder **Open** from the context menu or approval in **System Settings → Privacy & Security**.

The release icon source is `assets/AppIcon.png`, and the original generated image is retained at `assets/source/AppIcon-serial-original.png`. The build script generates and embeds `AppIcon.icns` automatically.

## Logs and privacy

Logs are stored at:

```text
~/Library/Logs/SPPConsoleBridge/bridge.log
```

Connection metadata and byte counters are logged. Console payload data is never logged. Consider redacting the Bluetooth address before posting logs publicly.

## Limitations

- Bluetooth Classic SPP/RFCOMM only; BLE UART is not supported.
- Serial BREAK and DTR/RTS line controls are not implemented.
- Pairing must be completed by macOS first.
- RFCOMM channel `1` is common but is not universal.
- IOBluetooth is a legacy macOS API whose behavior may change in future releases.

## Security

- The TCP service is bound to `127.0.0.1` and is not exposed to the LAN.
- Raw TCP has no authentication. Another local process on the same Mac could connect to the port and replace the current terminal client. Do not leave a privileged device console connected on an untrusted or shared Mac.
- The App contains no telemetry, update checks, or connections to external servers.
- It does not modify Bluetooth pairing records, system Bluetooth settings, or terminal client configuration.

## About the author and AI

The author is an ordinary network engineer, not a software developer. This project grew out of a real macOS Bluetooth console reconnection problem encountered at work. It began as a practical tool for personal use and is now shared in the hope that it can help other engineers facing the same issue.

The App's code, interface, and icon were generated by AI from the author's requirements, and the accompanying documentation was also prepared mainly with AI assistance. The author defined the requirements, tested the App in a real environment, and published the project. Because the author has limited software development experience, undiscovered issues may remain; test results, bug reports, and improvements are welcome.

## Third-party trademarks

Mac and macOS are trademarks of Apple Inc. The Bluetooth word mark and logos are owned by Bluetooth SIG, Inc. SecureCRT is a registered trademark of VanDyke Software, Inc. All other product names, model names, and trademarks belong to their respective owners. They are referenced only to identify compatibility, observed symptoms, or verified environments and do not imply authorization, sponsorship, endorsement, or affiliation.

## License

[MIT License](LICENSE)
