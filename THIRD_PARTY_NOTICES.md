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

The source revisions and recipe above are verified pointers, not a complete Corresponding Source bundle. The exact revisions of all linked libraries, patches and build inputs still need to be collected and reviewed before formal binary distribution.

## ANGLE archive

The pinned [ANGLE v1.0.1 release](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/tag/v1.0.1) supplies `libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vk_swiftshader.dll`, `vulkan-1.dll` and `zlib.dll`. These files were verified byte-for-byte against that archive (SHA-256 `cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a`). The archive contains no standalone license files. The component-specific notices, source revisions and the Microsoft DLL redistribution terms for this exact build remain to be matched and reviewed; the wrapper's MIT license does not cover the archive.

Dolby Vision is a trademark of Dolby Laboratories; this application is not Dolby-certified.
