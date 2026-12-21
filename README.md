# GREENLINK

Fast, offline, peer-to-peer file transfer for Android and Windows.

## Brand assets

- Official GREENLINK logo supplied by the project owner: `assets/images/greenlink_logo.png`.
- The logo is bundled as a Flutter asset and shown in the app header.

## What is implemented

- Flutter UI with dark glassmorphism styling, green receive and blue send themes.
- Persian (RTL) and English (LTR) UI toggle.
- QR session payload containing a LAN IPv4 address, TCP port, short-lived expiry, and cryptographically random 192-bit token.
- Direct TCP file transfer over a shared Wi-Fi/LAN or a phone hotspot; no cloud service or internet connection is used.
- Multi-file and recursive folder selection.
- Streaming file I/O in 64 KiB receive chunks; files are not loaded entirely into memory.
- Sender-side acceptance prompt, progress, speed, cancellation, safe destination filenames, duplicate-name handling, and SHA-256 file integrity verification.
- Windows receives into Downloads; Android receives into the app's documents directory.

## Important networking requirements

GREENLINK v1 uses ordinary local-network TCP. Both devices must be connected to the same Wi-Fi network, or one device must provide a hotspot and the other join it. The Wi-Fi access point must allow client-to-client traffic (some guest networks enable client isolation and block this). QR does not itself carry the file; it carries the local endpoint and authentication token.

Wi-Fi Direct peer discovery/group creation is not implemented in this first code drop. Bluetooth is not used as the bulk data channel because it is substantially slower than Wi-Fi. There is no internet relay or cloud fallback.

## Windows QR scanning limitation

Android has an in-app camera QR scanner. On Windows, paste the QR payload copied by the sender into the manual connection field. A Windows webcam scanner requires a separate camera/QR decoding integration and is not included in this initial cross-platform build.

## GitHub Actions

The included `.github/workflows/build.yml` builds the Android APK and Windows Release folder on pushes, pull requests, and manual workflow dispatch. Open the repository Actions tab and download the generated artifacts after both jobs complete.

## Generate platform scaffolding

Run these commands from the project root using Flutter 3.27+ and a current stable Android toolchain:

```bash
flutter create --platforms=android,windows .
flutter pub get
```

The `flutter create` command generates the standard Windows runner and Android Gradle wrapper files. Keep the GREENLINK `lib/`, `pubspec.yaml`, and Android manifest settings.

## Build Android APK

```bash
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`

## Build Windows executable

Run on Windows with Visual Studio 2022 and the Desktop development with C++ workload installed:

```powershell
flutter build windows --release
```

Output: `build\windows\x64\runner\Release\greenlink.exe` plus its required runtime files. Distribute the complete Release folder, not only the EXE.

## Run and test

```bash
flutter run -d <device-id>
flutter analyze
flutter test
```

Test first on two devices connected to the same non-isolated Wi-Fi. Select files on sender, generate QR, scan with Android receiver (or paste the QR JSON into Windows), approve on sender, and compare received file sizes / hashes.

## Protocol overview

1. Sender binds a TCP server on port 4040 and discovers a non-loopback IPv4 address.
2. QR contains `{v,type,host,port,token,device,expires}`.
3. Receiver connects and sends a length-prefixed JSON authentication frame.
4. Sender displays the incoming device and file list for approval.
5. Sender sends file count, all length-prefixed metadata frames, then each raw file body in order.
6. Receiver writes each body directly to a file and verifies byte count and SHA-256 hash.

Frames use a 4-byte unsigned big-endian length prefix. File bodies are raw bytes of the exact size in their metadata.

## Security / production hardening still recommended

- Add TLS or an authenticated encrypted session (the token currently authenticates the peer but file bytes are not encrypted).
- Encrypt the transport with TLS or an authenticated key exchange; SHA-256 integrity checks are already implemented.
- Add a QR replay/one-connection lock and explicit timeout UX.
- Add Android Wi-Fi Direct native integration and Windows camera QR scanning.
- Add resumable transfer with per-file chunk offsets.
- Add automated integration tests on physical Android and Windows devices.

Do not use this first release to transfer highly sensitive data over untrusted Wi-Fi until transport encryption and integrity verification are added.
