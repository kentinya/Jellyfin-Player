# Jellyfin Cinema 1.0.0 RC1 — Windows release candidate

A Windows-first Flutter/Jellyfin client focused on cinema-style browsing of films, TV series and music. This repository is being initialized from the RC1 source package; it is source code, not a compiled or validated EXE.

## Source package

The complete source tree is stored in `source/JellyfinCinema_RC1_source.tar.xz`. A repository workflow materializes the archive into normal source files after it is pushed to the compatibility-fix branch.

## Build on Windows

Prerequisites: Flutter stable SDK, Visual Studio with **Desktop development with C++**, and (for an installer) Inno Setup 6.

```powershell
powershell -ExecutionPolicy Bypass -File tool/check_windows.ps1
powershell -ExecutionPolicy Bypass -File tool/package_windows.ps1 -RequireInstaller
powershell -ExecutionPolicy Bypass -File tool/verify_release.ps1
```

To package a portable ZIP without the optional installer, omit `-RequireInstaller`.

## Jellyfin authentication compatibility

The API client uses the standard `Authorization: MediaBrowser ...` header for client identity and access tokens. Newer Jellyfin servers may ignore legacy `X-Emby-Authorization` headers when legacy authorization is disabled, leaving `request.App` null during login.

## Verification status

Flutter analyzer/tests, Windows packaging, and live-server login still need to be run in an environment with the Flutter SDK and a Jellyfin server.
