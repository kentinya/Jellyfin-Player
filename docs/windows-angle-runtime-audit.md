# Windows ANGLE candidate verification

This note records evidence from the original **ANGLE.7z**
(`cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a`).
It is not a clearance for any particular Windows installer.

The archived `zlib.dll` imports `VCRUNTIME140D.dll` and `ucrtbased.dll`.
Those are Debug CRT dependencies; the import table does not show that they
are shipped by Jellyfin Cinema, nor that the app actually needs this copy
of zlib. [Microsoft's guidance on Debug DLL redistribution](https://learn.microsoft.com/en-us/cpp/windows/preparing-a-test-machine-to-run-a-debug-executable)
does not license those Debug CRT DLLs for public distribution. Do not solve
the dangling import by bundling Microsoft's Debug DLLs.

The direct PE import tables of the archived `libEGL.dll` and
`libGLESv2.dll` do not name the four optional files in the trial below.
That observation cannot establish that none is loaded dynamically. The narrow
trial keeps the two version-traced ANGLE DLLs and removes
`zlib.dll`, `vk_swiftshader.dll`, `vulkan-1.dll` and the app-local
`d3dcompiler_47.dll` **only from an isolated Windows build copy**.
It exercises both full and reduced layouts via the Flutter texture and
native D3D11/WARP paths with the same audited libmpv. The process module snapshot distinguishes bundle, Windows System32 and other origins without showing full runner paths. The supported Windows OS compiler, if present, is not added to the package.

A passing Windows software-runner test does not qualify every hardware,
driver or graphics fallback. No production DLL, published asset, source
attribution, or Release gate is changed by the trial.
