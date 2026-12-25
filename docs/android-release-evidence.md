# Android stable distribution evidence

Target release: v1.1.3
Signing certificate SHA-256: c9546fc605012dd7d12d7e7f4e32e0689f61aa92c5f7991f47f18d65575aab0c

Record exact APK/source digests, the candidate build link, devices/OS and
the reviewer. Do not copy evidence from a debug build into the signed
production record. Inline evidence uses ` — Evidence: ...`.

## Build and packaging

[`android-preview.yml`](../.github/workflows/android-preview.yml) is the ARM64
Vidzer build for previews and [paired releases](../.github/workflows/paired-release.yml).
The v1.1.1 APK uses Android API 37 and Media3 1.12.0-rc01. New builds use
Media3 1.12.0-rc02 with the bundled decoder extensions.
For a signed candidate, set `release_tag` to the version matching
`mobile/pubspec.yaml`. The APK name, version code and source archive name are
derived from that tag. The Android artifact contains the APK, its matching
Vidzer and Media3 native source archive, and `SHA256SUMS-Android.txt`.

The build log must show the pre-strip libmpv symbol checks for
`ff_truehd_decoder`, `ff_dovi_split_bsf`, `mp_dovi_split_dispatch` and
`mp_enhancement_pair_create`. The APK check compares both packaged Vidzer
libraries with the build's ARM64 JAR and verifies that the embedded FFmpeg
configuration contains `--enable-decoders` and omits `--disable-decoders`.

## Device retest

The v1.1.2 development test on Xiaomi 25032RP42C (jinghu, Android API 37) used a
separate application ID and test key. With spatialization disabled on the
player, two Dolby Vision P5 seeks used the system E-AC-3 decoder and XRing
Dolby Vision decoder without AudioTrack invalidation. The tester reported
synchronized playback. The release code limits this workaround to the
built-in speaker route at open. Production APK retesting remains pending.

For v1.1.3, verify libmpv HDR direct output on a high-refresh display after
screen off/on and 120 ↔ 60 Hz switching. Record frame pacing, recovery
or Surface loss, and measured A/V offset before and after the switch.

Retest of the exact candidate APK is pending. On the Samsung
SM-F721N, use the exact candidate APK and record its SHA-256, Android
version, playback diagnostics and log for the following cases.

- Play a Dolby Vision P5 original and record the engine, decoder, output
  mode and first frame.
- Play a TrueHD track in libmpv and verify audible PCM output and advancing
  playback. Record the selected audio track and decoder.
- Play an AV1 HDR10 or HLG original on the Media3 software path and record
  the selected decoder, verified HDR Surface and first frame.

## Production sign-off

- [ ] Production signing key custody and offline backup verified; accepted certificate SHA-256 recorded.
- [ ] The actual ARM64 APK libraries match their corresponding-source recipes and notices.
- [ ] Rebuild and re-sign after relinking with an independently modified LGPL library; confirm a clean installation runs.
- [ ] Real Android phone/tablet checks cover login/resume, original playback, track switches and the representative Dolby Vision, TrueHD and AV1 HDR paths above.
- [ ] Test upgrading a previous APK carrying the same release certificate and application ID when one exists; the debug preview can remain installed separately.
- [ ] Verify the staged candidate contains the exact signed APK, native corresponding source, and matching SHA-256 list.
