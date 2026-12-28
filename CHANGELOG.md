# Jellyfin Cinema changelog

## [1.1.30](docs/releases/v1.1.30.md)

- Windows uses a frameless window that still supports dragging and resizing. Playback opens on black, and fullscreen changes keep app controls in step with the native window.
- Windows and Android open the series episode list from Continue Watching and keep media details steady during navigation.
- Android shows a black screen before the first video frame and requests landscape without blocking playback on devices that stay in portrait.
- Android adds hold-to-play at 2× and 10-second skip by double-tap or keyboard arrows. The in-player episode picker opens on the current season and episode.

## [1.1.21](docs/releases/v1.1.21.md)

- Save and switch between multiple Jellyfin servers on Windows and Android without signing in each time. Home shows only the active server's content.
- Add light and dark glass themes, and refresh Home, search, library, and media details across both platforms.
- Rework the Windows playback controls and keep the native HDR surface aligned during fullscreen transitions. Restore the original window bounds on exit.
- Update Android movie and series details for phones and tablets, and add an optional memory buffer size for Media3 and libmpv.

## [1.1.11](docs/releases/v1.1.11.md)

- Show HDR tone-mapping choices for the current local gpu-next render path on Windows and Android. The default curve is unchanged.
- Add independent gamut-mapping controls on Windows. Windows picture presets leave manual HDR tone mapping alone.
- Add opt-in Android refresh-rate matching, libmpv HDR peak-luminance calibration, and local Shader loading for the highest picture preset.
- Render Android SDR-to-HDR directly through libmpv gpu-next on supported 10-bit PQ windows, and report the selected output path in playback diagnostics.
- If Android loses the native libmpv surface during playback, playback pauses and must be reopened instead of falling back to the Flutter texture.

## [1.1.10](docs/releases/v1.1.10.md)

- Open Libraries, Settings, and Search as separate pages on Windows and Android. Refresh Home by pulling down instead of using a refresh button.
- Give the featured artwork more room on Android phones without changing its tablet proportions.
- Android Media3 targets 300 nits for primary text captions on the supported PQ subtitle layer. libmpv uses its own gpu-next subtitle rendering with a 300-nit target on supported HDR playback paths. Both keep regular captions as a fallback and add no background box.

## [1.1.4](docs/releases/v1.1.4.md)

- Redesign Home for Windows, Android phones, and Android tablets with a swipeable featured backdrop, separate viewing shelves, and four bottom navigation entries.
- Keep subtitles clear when playback controls are visible. Android uses outlined white text and anchors ordinary primary dialogue inside the picture rather than in the black bar.

## [1.1.3](docs/releases/v1.1.3.md)

- Android paces libmpv HDR direct output with display vsync and falls back to low-frequency rendering when frame callbacks stall.
- Android avoids waiting for libmpv's target display time inside the HDR render call, leaving more of each vsync interval available for rendering.

## [1.1.2](docs/releases/v1.1.2.md)

- Android avoids speaker spatialization on Xiaomi jinghu to keep audio and video in sync after seeking. System audio decoders remain the first choice.
- Android updates Media3 to 1.12.0-rc02 and lets selected hardware video tracks with advisory level warnings pass through the existing first-frame checks.
- Android uses outlined text with a transparent background by default and moves dialogue toward the lower letterbox bar when available.
- Windows improves HTTPS startup, HEVC recovery and explanations of direct-play failures.

## [1.1.1](docs/releases/v1.1.1.md)

- Android verifies 10-bit output again after the first EGL swap on drivers that initially report an 8-bit buffer.
- Android keeps remote originals loading while data arrives, improves fallback for legacy codecs and drains short audio tracks at playback end.
- Windows scrolls the home screen more smoothly and allows more time to open large HTTPS streams.

## [1.1.0](docs/releases/v1.1.0.md)

- Released Windows x64 and Android ARM64 packages together, with improved session restoration and music playback.

## 1.0.2

- Redesign video playback controls as a floating bar with centered playback and seek buttons, volume on the left, and episodes, audio tracks, subtitles and fullscreen on the right.
- Keep timeline thumbnails, keyboard shortcuts and automatic hiding. The music player layout is unchanged.

## 1.0.1

- Give Home a full-width featured banner with floating navigation and Continue Watching beneath it. Keep movie sorting and filters in a separate poster view.
- Add a dedicated music Now Playing page with large cover art, synchronized lyrics and an in-page playback queue. Click the bottom-bar artwork to open or collapse it; click a timed lyric to seek.

## 1.0.0

- Quick Connect and updated home, movie, and series views alongside account/password sign-in.
- Original-first, original-only, and smooth-first playback strategies, clearer delivery diagnostics, and current-playback software decode recovery.
- Improved first-frame startup, resume, episode switching and progress reporting.
- Picture controls and presets for HDR mapping, scaling, chroma, debanding and dithering.
- Optional WASAPI exclusive mode and HDMI passthrough, current-session audio device switching and audio diagnostics.
- Cache and frame-drop diagnostics, audio-delay correction, high-bitrate cache option and an opt-in temporary Windows refresh-rate trial.
- Jellyfin Trickplay thumbnails, chapters, manual intro/outro skipping and secondary text subtitles where supported.
- Windows artifact, install, upgrade and Jellyfin protocol checks. See the [third-party notices](THIRD_PARTY_NOTICES.md) before distribution.

## 1.0.0-rc.9

- Single-click the video to show/hide controls; double-click to pause/resume. Fullscreen remains on its button and F/F11.
- Put 10-second rewind and forward controls beside play/pause, with keyboard shortcuts and on-screen feedback.
- Preview seek position locally and commit a single seek on release; clamp keyboard/button seeks.
- Hide all gradients and cursor with controls; hold controls during hovering, scrubbing and panels.
- Continuous volume slider, mute restoration, wheel volume, and consolidated side-panel playback settings, audio and subtitle selection.

## 1.0.0-rc.8

- Replace the Windows fullscreen implementation, not just its UI state: the local cinema_window plugin operates on the actual root HWND, covers the monitor including the taskbar, verifies both the outer and client rectangles and preserves the original window placement and styles.
- Keep window_manager's existing frameless state untouched during fullscreen, avoiding its first-entry no-op and native caption restoration bug.
- Serialize focus/transition operations and publish the Flutter fullscreen state only after native geometry has been verified.
- Add a real Win32 HWND smoke test to Windows CI, including repeated entry/exit, maximized-window restoration and foreground z-order.

## 1.0.0-rc.7

- Add HEVC Main/Main 10 profile conditions and explicit 8-channel audio capability for the MPV client.
- Advertise embedded PGS/PGSSUB playback and server subtitle-encode fallback; add common external text subtitle formats.
- Translate Jellyfin PlaybackInfo errors separately: NoCompatibleStream (server returned no readable media source), NotAllowed, and RateLimitExceeded. Distinguish an empty MediaSources list from sources that have no direct or transcode path.
- Add regression coverage for the reported P8.1 + TrueHD 7.1 + default PGSSUB resource metadata.

## 1.0.0-rc.6

- Enter Windows fullscreen from the original normal/maximized state instead of maximizing first; use temporary topmost while focused so the taskbar is covered, releasing topmost on Alt+Tab and restoring the prior setting on exit.
- Explicitly advertise HEVC Dolby Vision HDR10-compatible ranges (P8.1, including DOVIWithHDR10Plus) to Jellyfin while not claiming enhancement-layer profiles.
- Parse DV BL compatibility ID, level, RPU/EL flags and HDR10+ metadata; label Profile 8.1 accurately.
- Capture decoder errors emitted during open, verify P8.1 video parameters, retry once with software decode, then request server video transcode if needed.

## 1.0.0-rc.5

- Experimental native mpv gpu-next surface with a newer Windows libmpv; detect Dolby Vision sources and request server video conversion when native output cannot start. The output is HDR/SDR mapped, not certified Dolby Vision passthrough.
- Hide the window immediately when closing and bound concurrent stop reports to one shared deadline.
- Redesign movie and individual episode details with a cinematic backdrop, episode still, viewing progress, rating, summary and series navigation.

## 1.0.0-rc.4

- Unify native fullscreen and player chrome state; one action enters fullscreen and exit restores the previous normal/maximized window.
- Add double-click, F/F11 and Esc shortcuts and a fullscreen exit icon.
- Add a live playback information panel using actual libmpv properties, with source metadata presented separately.
- Add direct season/episode browsing in series details and in-player episode switching; display episode thumbnails, watch progress and current selection.

## 1.0.0-rc.3

- Replace custom caption buttons with the window manager caption widget for reliable window controls.
- Rework playback controls and track selectors into a cinematic control dock and readable track cards.
- Raise subtitle rendering above the visible control dock and improve CJK font, outline and shadow defaults.
- Expand Jellyfin playback capability negotiation, distinguish DirectPlay from DirectStream, and request high-bitrate source playback before transcoding.
- Preserve Jellyfin track metadata including language, codec, channel layout, sample rate, forced/default flags, dimensions, frame rate and HDR color metadata.
- Configure libmpv for safe automatic hardware decoding, HDR color-space signaling, automatic output channel layout and improved subtitle rendering.
- Pass the latest resume position to PlaybackInfo and libmpv Media.start; report the actual playback method.

## 1.0.0-rc.2

- Fix custom caption close hit target and flush playback progress before closing.
- Refresh Jellyfin user progress and use the native media start position.
- Localize track language names, remove pseudo-track duplicates, show codec and selected state.
- Derive Windows artifact version from pubspec and show the version in the title bar.

## Previous changes (since RC1)

- Use Jellyfin's standard `Authorization: MediaBrowser` header for client identity and access tokens. This fixes login failures on newer servers where legacy `X-Emby-*` authorization headers are disabled.
- Add a regression test covering login identity metadata and token propagation.

## 1.0.0-rc.1 (2026-11-04) — Windows release candidate

- Advanced package, Inno Setup and API client version labels to `1.0.0-rc.1`.
- Portable release packaging validates executable, `data` directory and runtime DLLs before packaging.
- SHA-256 manifest is now generated for actual ZIP and installer artifacts; `tool/verify_release.ps1` verifies outputs against it.
- Packaging can require an installer explicitly (`-RequireInstaller`) to fail closed when Inno Setup is unavailable.
- GitHub Actions now verifies package checksums before publishing candidate build artifacts.
- Clear retained audio API reference when the global music session stops.
- Added reproducible local validation guidance.

### Verification

Static source/ZIP structure checks only in this environment. Flutter SDK, Dart analyzer, Windows build host, and Jellyfin server verification were unavailable. **This is not a stable 1.0 release.**
