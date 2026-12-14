# Third-party runtime components — Windows x64

The Windows HDR renderer uses [media_kit_hdr 0.1.0](https://pub.dev/packages/media_kit_hdr/versions/0.1.0) and [media_kit_hdr_libs_windows 0.1.0](https://pub.dev/packages/media_kit_hdr_libs_windows/versions/0.1.0). Their wrappers use MIT; the native Windows libmpv binary is separately distributed under GPLv3 according to the Windows package notice. These component terms do not specify a license for the application itself.

- [media_kit_hdr MIT text](third_party/windows/media_kit_hdr-MIT.txt)
- [media_kit_hdr_libs_windows MIT text](third_party/windows/media_kit_hdr_libs_windows-MIT.txt)
- [GNU GPL version 3 text](third_party/windows/GPL-3.0.txt)
- [SHA-256 of the packaged native DLLs covered by this notice](third_party/windows/runtime-sha256.txt)
- The Flutter-generated dependency notices are in `data/flutter_assets/NOTICES.Z`.

## libmpv and FFmpeg

- Binary: `libmpv-2.dll`, mpv v0.42.0-248-g97f1d5071. The DLL was verified byte-for-byte against [mpv-dev-x86_64-20261204-git-97f1d50712.7z](https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261204/mpv-dev-x86_64-20261204-git-97f1d50712.7z), SHA-256 `eab23d8f7ccdc68e09c12372338a23fee8e279e6f74ddccc5b449cf2919ad201`. This is a binary archive, not a source archive.
- [mpv source at 97f1d50712d2](https://github.com/mpv-player/mpv/tree/97f1d50712d2f1256a6a99a5031a91ba9804e65b).
- [FFmpeg source at 2c28a8c9aae2](https://github.com/FFmpeg/FFmpeg/tree/2c28a8c9aae2e2fbcea959c7102922808a835b01). This revision is reported by the bundled DLL and the upstream release's FFmpeg assets.
- [Exact upstream Windows build recipe at 75033c1e5b20](https://github.com/shinchiro/mpv-winbuild-cmake/tree/75033c1e5b207aee88d0c44a5839331ba64dfb5d), linked by the [upstream binary release](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261204). Its [FFmpeg configuration](https://github.com/shinchiro/mpv-winbuild-cmake/blob/75033c1e5b207aee88d0c44a5839331ba64dfb5d/packages/ffmpeg.cmake) enables GPL and version-3 components.

The source revisions and recipe above are verified pointers, not a complete Corresponding Source bundle. The [x86_64 build log](https://github.com/shinchiro/mpv-winbuild-cmake/actions/runs/47232390722/job/144702648879) shows cached source checkouts and live updates, including libplacebo. The public release contains binaries, and the workflow's detailed build-log artifact was retained for one day. The exact source checkout snapshot, including linked libraries and patches, is not part of the public release. See [the provenance review](https://github.com/kentinya/Jellyfin-Player/blob/release/1.0-validation/docs/windows-runtime-provenance.md) in the repository.

## ANGLE archive

The pinned [ANGLE v1.0.1 release](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/tag/v1.0.1) supplies `libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vk_swiftshader.dll`, `vulkan-1.dll` and `zlib.dll`. These files were verified byte-for-byte against that archive (SHA-256 `cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a`). The archive itself contains no standalone license files.

- `libEGL.dll` and `libGLESv2.dll` report ANGLE 2.1.18844 and Git hash `2693b03eba82` in their embedded version information. [ANGLE source at the reported revision](https://github.com/google/angle/tree/2693b03eba82a424a19febaacaab4115a45b7682) · [ANGLE license text](third_party/windows/ANGLE-BSD-3-Clause.txt).
- `zlib.dll` contains the version string 1.2.12. [zlib license text from the zlib revision pinned by that ANGLE source](third_party/windows/zlib-1.2.12.txt). The zlib version string does not independently prove its exact source revision.
- The ANGLE source's dependency file identifies candidate SwiftShader and Vulkan-Loader revisions. That is not proof those separate DLLs were built from those revisions. The available Microsoft DLL reports 10.0.20348.1. The SDK redistributable copy and terms for the exact file still need verification. The wrapper's MIT license does not cover the archive.

Dolby Vision is a trademark of Dolby Laboratories; this application is not Dolby-certified.
