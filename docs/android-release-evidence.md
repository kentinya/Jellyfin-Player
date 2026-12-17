# Android stable distribution evidence

Target release: v1.1.0
Signing certificate SHA-256: pending

Record exact APK/source digests, the candidate build link, devices/OS and
the reviewer. Do not copy evidence from a debug build into the signed
production record. Inline evidence uses ` — Evidence: ...`.

- [ ] Production signing key custody and offline backup verified; accepted certificate SHA-256 recorded.
- [ ] The actual ARM64 APK libraries match their corresponding-source recipes and notices.
- [ ] Rebuild and re-sign after relinking with an independently modified LGPL library; confirm a clean installation runs.
- [ ] Real Android phone/tablet checks cover login/resume, playback/track switches and representative HDR/HLS paths.
- [ ] Test upgrading a previous APK carrying the same release certificate and application ID when one exists; the debug preview can remain installed separately.
- [ ] Verify the staged candidate contains the exact signed APK, native corresponding source, and matching SHA-256 list.
