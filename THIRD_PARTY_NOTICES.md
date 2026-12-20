# Third-party runtime components — Windows x64

The Windows HDR renderer uses [media_kit_hdr 0.1.0](https://pub.dev/packages/media_kit_hdr/versions/0.1.0) and [media_kit_hdr_libs_windows 0.1.0](https://pub.dev/packages/media_kit_hdr_libs_windows/versions/0.1.0). Their wrappers use MIT; the native Windows libmpv binary is separately distributed under GPLv3 according to the Windows package notice. These component terms are independent of the application’s [GPL-3.0-only license](LICENSE).

- [media_kit_hdr MIT text](third_party/windows/media_kit_hdr-MIT.txt)
- [media_kit_hdr_libs_windows MIT text](third_party/windows/media_kit_hdr_libs_windows-MIT.txt)
- [GNU GPL version 3 text](third_party/windows/GPL-3.0.txt)
- [SHA-256 of the packaged native DLLs covered by this notice](third_party/windows/runtime-sha256.txt)
- The Flutter-generated dependency notices are in `data/flutter_assets/NOTICES.Z`.

## libmpv and FFmpeg

Windows ships `libmpv-2.dll` from the [official mpv v0.42.0 x64 GPL build](https://github.com/mpv-player/mpv/releases/download/v0.42.0/libmpv-v0.42.0-x86_64-w64-mingw32-gpl.zip). The archive and DLL are pinned by SHA-256 in the packaging scripts. The upstream `LICENSE.GPL` is included in the package as `third_party/windows/libmpv-LICENSE.GPL`.

The upstream release documents the build's GPLv3 terms and FFmpeg configuration. [Release notes](https://github.com/mpv-player/mpv/releases/tag/v0.42.0) · [mpv v0.42.0 source](https://github.com/mpv-player/mpv/tree/v0.42.0) · [Official build run](https://github.com/mpv-player/mpv/actions/runs/41936479105)

## ANGLE archive

The pinned [ANGLE v1.0.1 release](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/tag/v1.0.1) supplies `libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vk_swiftshader.dll`, `vulkan-1.dll` and `zlib.dll`. These files were verified byte-for-byte against that archive (SHA-256 `cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a`). The archive itself contains no standalone license files.

- `libEGL.dll` and `libGLESv2.dll` report ANGLE 2.1.18844 and Git hash `2693b03eba82` in their embedded version information. [ANGLE source at the reported revision](https://github.com/google/angle/tree/2693b03eba82a424a19febaacaab4115a45b7682) · [ANGLE license text](third_party/windows/ANGLE-BSD-3-Clause.txt).
- `zlib.dll` contains the version string 1.2.12. [zlib license text from the zlib revision pinned by that ANGLE source](third_party/windows/zlib-1.2.12.txt). The zlib version string does not independently prove its exact source revision.
- The ANGLE source's dependency file identifies candidate SwiftShader and Vulkan-Loader revisions. That is not proof those separate DLLs were built from those revisions. The available Microsoft DLL reports 10.0.20348.1. The SDK redistributable copy and terms for the exact file still need verification. The wrapper's MIT license does not cover the archive.

Dolby Vision is a trademark of Dolby Laboratories; this application is not Dolby-certified.
