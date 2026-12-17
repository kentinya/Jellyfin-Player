# Third-party runtime components (Windows x64)

Jellyfin Cinema itself is [GPL-3.0-only](LICENSE). The independently built
`libmpv-2.dll` is LGPL-3.0-or-later. The two Flutter HDR wrappers use MIT, and
ANGLE retains its BSD terms. The packaged license texts and checksum manifest
are under `third_party/windows/`; Flutter-generated notices are in
`data/flutter_assets/NOTICES.Z`.

## libmpv and FFmpeg

The Windows runtime uses [libmpv-windows-20261113-2, recipe 1.2.0](https://github.com/immuch360/libmpv-builds/releases/tag/libmpv-windows-20261113-2).
The x64 archive, actual DLL and corresponding-source archive are independently
pinned by SHA-256 by the packaging tools. The original BUILDINFO and complete
license directory from the binary archive accompany the DLL. The archive's
LGPL v3 text is under `third_party/windows/libmpv/licenses/ffmpeg/COPYING.LGPLv3`.
This build identifies mpv `0b7ed670f7c353dd3dd4f8ae0fc788a181a15aa6`,
FFmpeg `5b9a3ad71a4b54979e7afc3a1a4269763c4f41fc`, and build recipe
`fdf75129fc694b5ca555ce73cffc43bb6943ae13`.

[Corresponding Source for this exact DLL](https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/libmpv-windows-20261113-2-sources.tar.xz)
must also accompany public release assets; the SHA-256 is
`7183615e85410957e71a7c3927356019d329591121fdf24fb90f29b8cf4f9073`.
The application dynamically loads libmpv. To try a rebuilt ABI-compatible library,
close the app and replace `libmpv-2.dll` alongside the EXE in a writable portable
copy. Keep a backup of the original DLL. The installer does not require a
runtime code-signature or hash match for user-supplied replacement libraries.

## ANGLE

`libEGL.dll` and `libGLESv2.dll` are the exact files from the pinned
[ANGLE v1.0.1 archive](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/tag/v1.0.1).
They identify ANGLE 2.1.18844 at
[2693b03eba82](https://github.com/google/angle/tree/2693b03eba82a424a19febaacaab4115a45b7682).
See `third_party/windows/ANGLE-BSD-3-Clause.txt`.
The app does not package an app-local Microsoft D3D compiler, SwiftShader,
Vulkan loader, or standalone zlib DLL. This does not remove licenses for
libraries linked inside libmpv. Windows provides its own D3D compiler where
available.

This replaces the package notice for this candidate only. It does not provide
corresponding source for any historical shinchiro-based package.
