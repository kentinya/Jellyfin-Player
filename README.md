# Jellyfin Cinema — Windows Jellyfin player

A Windows-first Flutter/Jellyfin client for films, TV series and music. Source archives and Windows packages are published from version tags on the repository's Releases page.

## Build on Windows

Prerequisites: Flutter stable SDK, Visual Studio with **Desktop development with C++**, and (for an installer) Inno Setup 6.

Run the following commands from the extracted project directory in PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File tool/check_windows.ps1
powershell -ExecutionPolicy Bypass -File tool/package_windows.ps1 -RequireInstaller
powershell -ExecutionPolicy Bypass -File tool/verify_release.ps1
```

To package a **portable ZIP without the optional installer**, omit `-RequireInstaller`.

Expected outputs **only after a successful Windows build**:

- `build/windows/x64/runner/Release/` — full application directory including runtime DLLs and data.
- `dist/Jellyfin-Cinema-1.0.0-Windows-x64-portable.zip`
- `dist/Jellyfin-Cinema-1.0.0-Windows-x64-Setup.exe` — only when Inno Setup builds successfully.
- `dist/SHA256SUMS.txt` — actual SHA-256 checksums of produced packages.

Publishing a GitHub Release with a version tag (for example `v1.0.0`) automatically builds the tagged Windows x64 source and attaches the verified Setup EXE, portable ZIP, and `SHA256SUMS.txt`. For a Release that already exists, run the **Windows installer build** workflow on `main` with its tag in `release_tag`. The workflow does not overwrite differing existing files. Ordinary push and PR builds do not publish packages.

## Jellyfin authentication compatibility

The API client sends client identity and access tokens through the standard
`Authorization: MediaBrowser ...` header. This is required by newer Jellyfin
servers when legacy `X-Emby-*` authorization headers are disabled (including
the `request.App` null failure seen with older clients).

## Features inherited from V0.9

Secure token storage, Jellyfin server sign-in, films, TV seasons/episodes, music queue and mini-player, resume/next-up, external subtitles, playback media-source negotiation, Windows shortcuts, remote search/pagination and network error classification.

## RC10 playback validation

See the [Windows playback validation matrix](docs/rc10-playback-validation.md) for SDR, HDR10 and Dolby Vision P5/P7/P8.1. Automated metadata checks do not certify display output.

## Playback capability notes

The client advertises common codecs and containers supported by its bundled libmpv/FFmpeg stack and requests DirectPlay / DirectStream before server transcoding. Actual eligibility remains determined by the Jellyfin server, source container, codec profile, subtitles, network bitrate and this Windows machine. Hardware decoding uses libmpv auto-safe; HDR signaling uses the renderer's target-colorspace hint and does not guarantee HDR output on every display. Multichannel output follows the active Windows audio device's capabilities; bitstream passthrough is not forced.

## Not yet verified

See the [release checklist](RELEASE_CHECKLIST.md) for outstanding Windows compatibility, device checks, third-party distribution review and signing. Automated install and playback-protocol tests do not certify HDR, HDMI or GPU behavior.

### Experimental Dolby Vision path (RC9)

Windows uses the pinned media_kit_hdr 0.1.0 and its Windows libmpv distribution. The native gpu-next surface can reshape Dolby Vision into a supported HDR/SDR output; it is not a Dolby-certified output path. If native output cannot start, the client requests H.264 video conversion from Jellyfin for identified DV sources instead of displaying incorrect colors with the legacy texture path. Server tone mapping and Windows/GPU compatibility still require testing. See THIRD_PARTY_NOTICES.md before distributing binaries.

### Dolby Vision Profile 8.1 (RC9)

The Windows client advertises HEVC `DOVIWithHDR10` and `DOVIWithHDR10Plus` as supported ranges for the mpv 0.42 gpu-next path. It records `DvBlSignalCompatibilityId`, RPU/EL flags and HDR10+ metadata. If a P8.1 direct-play attempt fails to produce video, it retries once with software decoding and then requests a video transcode with stream copy disabled. Actual P8.1 playback still requires testing with the user's sample, Windows HDR settings, GPU and display.

### Windows fullscreen (RC9)

The in-repository `packages/cinema_window` plugin owns fullscreen on Windows. It verifies physical monitor coverage and restores the saved Win32 window placement and styles without changing window_manager's frameless state. The build script explicitly builds and runs a real HWND smoke test. The smoke test does not substitute for manual testing of the integrated HDR surface, display scaling and Explorer taskbar behavior on a user's machine.

### Player controls (RC9)

Single click on the video toggles controls; double click toggles play/pause. F/F11 toggles fullscreen; Escape exits fullscreen or hides controls. Left/right seek 10 seconds, up/down or the mouse wheel adjust volume, M toggles mute, I opens playback information, E opens episodes. Dragging the timeline previews the position and seeks once on release.
