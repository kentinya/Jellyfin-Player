# Jellyfin Cinema changelog

## 1.0.0-rc.3

- Restore the native Windows title bar and OS-managed caption buttons; keep progress-safe close handling without custom frameless hit testing.
- Replace plain audio/subtitle lists with a centered dark track picker, clear language/codec metadata, default labels, and selected-track state.
- Use consistent track display titles and increment Windows build metadata.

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
- Added release gates and reproducible local validation guidance.

### Verification

Static source/ZIP structure checks only in this environment. Flutter SDK, Dart analyzer, Windows build host, and Jellyfin server verification were unavailable. **This is not a stable 1.0 release.**
