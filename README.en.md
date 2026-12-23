<p align="center"><img src="docs/readme/cover.svg" alt="Jellyfin Cinema for Windows and Android" width="100%"></p>

<p align="center"><strong>Pick up where you left off in your Jellyfin library.</strong><br>Browse movies, TV and music in one client. Stable releases are available for Windows x64 and Android ARM64 phones and tablets.</p>

<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong></p>

| Channel | Download |
| :--- | :--- |
| **Stable** | [GitHub Releases](https://github.com/kentinya/Jellyfin-Player/releases/latest). The latest stable release includes the Windows x64 installer and portable ZIP plus a signed Android ARM64 APK. |
| **Android development preview** | [ARM64 preview builds](https://github.com/kentinya/Jellyfin-Player/actions/workflows/android-preview.yml). Open a successful run with a preview artifact and download it under Artifacts (sign-in required). |

The production Android app can coexist with the preview. It needs a first sign-in and upgrades with the same production certificate. Previews signed by different debug keys cannot necessarily overwrite each other; don't uninstall a working build just to test one.

## Windows screenshots

**Home.** Change the featured poster yourself, then jump back to what you were watching or browse recently added titles.

<img src="docs/readme/home.webp" alt="Home with a featured poster and Continue Watching" width="100%">

| Movie library | Video player |
| :--- | :--- |
| <img src="docs/readme/movies.webp" alt="Filterable movie poster grid" width="100%"> | <img src="docs/readme/video.webp" alt="Floating video controls with a seek bar" width="100%"> |

**Now Playing.** Select the cover in the bottom bar to open the full music player. Switch between the queue and synced lyrics, or select a timed line to seek.

<img src="docs/readme/music.webp" alt="Music player with album art and synced lyrics" width="100%">

<sub>The home view is rendered from the current desktop Flutter layout with a sample library. The player and Now Playing captures illustrate the existing controls. Sample photos are from <a href="https://unsplash.com/license">Unsplash</a>.</sub>

## Getting started

1. Open the [latest stable release](https://github.com/kentinya/Jellyfin-Player/releases/latest) and install the Windows x64 package or fully extract its portable ZIP. On Android, install the signed ARM64 APK from the same page. Compare the SHA-256 with the release's `SHA256SUMS.txt` for Windows or `SHA256SUMS-Android.txt` for Android.
2. Enter your Jellyfin server address. Sign in with your account, or approve a Quick Connect code from another signed-in device if your server has enabled it.
3. Pick up from Continue Watching or browse your server's libraries. This client does not host or provide media.

## Current features

These features describe the current source, not every older installer.

| Area | Windows | Android |
| :--- | :--- | :--- |
| **Library and sign-in** | Jellyfin libraries, Continue Watching, featured titles, and a persistent device ID. | Phone and tablet layouts, actual Jellyfin libraries, search, filters, Quick Connect and resume. |
| **Session recovery** | Offline/403 failures preserve the session for retry; 401 returns to sign-in. Sign-out attempts server-side token revocation. | Startup verifies the saved session. 403/offline failures can be retried without losing it. Trusted LAN HTTP can remember a session, resolve private IPv4 hostnames and play same-origin Jellyfin HLS; network changes require reconfirmation. |
| **Video and subtitles** | A generic device profile requests the original file for direct play. Local track switching, media details, a configurable read-ahead cache, chapters, dual text subtitles and Jellyfin timeline tools. | libmpv or Media3 depending on source and device; picture-in-picture, gestures, audio and external/dual text subtitles. Chapters, thumbnails and skip markers depend on metadata. |
| **Picture and sound** | HDR tone mapping, scaling, debanding, optional WASAPI exclusive mode and HDMI passthrough. Playback preferences persist. | Device-aware HDR/Dolby Vision paths, local HDR-to-SDR mapping for compatible sources, and scaling/chroma/debanding on the libmpv texture path. HDMI passthrough is conditional on the route and track. |
| **Music** | Independent volume, multi-disc ordering, shuffle without repeats within a cycle, queue, and synced lyrics. | Keep listening across libraries with a mini player and system media controls. Temporary focus loss can resume; unplugging headphones or manual pause does not. |

Actual HDR, HDMI receiver output, headphone switching and background streaming are hardware-dependent and not verified on every device. See the [Android guide](mobile/README.md) and [desktop parity notes](mobile/DESKTOP_PARITY.md).

## Android screenshots

The phone layout uses bottom navigation; tablets have room for a side-by-side layout. Captures are rendered from the current app with a sample library.

| Phone | Tablet |
| :---: | :---: |
| <img src="docs/readme/android-phone-home.webp" alt="Android phone home screen" width="270"> | <img src="docs/readme/android-tablet-home.webp" alt="Android tablet split home layout" width="630"> |

## Development

Flutter powers the UI. Windows uses libmpv, and Android uses Vidzer libmpv and Media3. Windows requires the Flutter version pinned in CI and the Visual Studio **Desktop development with C++** workload. Building the installer also requires Inno Setup 6.

[Paired release workflow](.github/workflows/paired-release.yml) · [Windows build workflow](.github/workflows/windows-build.yml) · [Android build workflow](.github/workflows/android-preview.yml) · [Changelog](CHANGELOG.md) · [Release checklist](RELEASE_CHECKLIST.md) · [Windows runtime provenance](docs/windows-runtime-provenance.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

[Android first signing setup](docs/android-signing.md) · [Android native notices](mobile/android/ANDROID_VIDZER_PREVIEW_NOTICES.md)

Project code: [GPL-3.0-only](LICENSE). See [licensing and third-party notices](LICENSING.md).
