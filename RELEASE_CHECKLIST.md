# Windows release checklist

## Historical evidence (does not clear a new candidate)

- [x] [v1.0.2 / build 166](https://github.com/kentinya/Jellyfin-Player/actions/runs/49585023132): Windows 11 24H2 (10.0.26100.33828), x64, Flutter 3.50.3 / Dart 3.14.3, Visual Studio 2026 18.12.1, commit `1fc3a836494d772b3baac32220bcd10330b9d8aa`.
- [x] Build 166: Flutter doctor, analysis/tests/compile, Inno Setup 6.7.1, package hashes, portable contents, and clean install/uninstall passed in CI. Packaged notices and DLL checksums passed; this did not prove legal clearance or interactive Windows 10 and Windows 11 coverage.
- [x] [Build 149](https://github.com/kentinya/Jellyfin-Player/actions/runs/49282892715): build 98 overlay install and isolated Jellyfin 12.4 session/resume protocol smoke passed on the 1.0 candidate, not re-tested by build 166. The fixture did not exercise a live Windows credential migration or actual video output.
- Existing tags v1.0.0–v1.0.2 are historical publications. Their existence is not stable-gate evidence or an approval for new uploads. This change does not edit or remove those tags or assets.

## v1.1.0 candidate engineering evidence (not stable sign-off)

- [Windows build 183](https://github.com/kentinya/Jellyfin-Player/actions/runs/50044134981), commit `11634822aabbd0e207a1de14324b936f0fe60b8a` on the isolated validation branch: packaged and installed the pinned replacement DLL and its original license files; clean install/uninstall checked all 124 files.
- The actual Windows portable ZIP played synthetic 8/10-bit Flutter texture and 10-bit D3D11/WARP fixtures. The OS compiler was loaded from System32; it was not redistributed. This does not validate HDR or Dolby Vision output on a physical display.
- The same installer upgraded the published v1.0.2 installer in place and opened successfully with no stale files; it preserved synthetic profile data, not a saved live Jellyfin login.
- The corresponding-source archive was downloaded and verified against its pinned SHA-256. No test package or new release was published.

## Next candidate

Target release: v1.1.0

Set the exact candidate tag (e.g. `v1.0.3-rc.1` or `v1.0.3`) and record an owner, date and concrete evidence inline for each checked item using ` — Evidence: ...`. Reset the evidence when changing the candidate scope. CI runs on code changes without uploading binaries. Previews and Release uploads require every binary-distribution gate; stable uploads also require all stable-qualification gates. Use the [paired workflow](.github/workflows/paired-release.yml) only after Windows and [Android evidence](docs/android-release-evidence.md) are ready. It does not publish a tag with an incomplete platform asset set. CI cannot undo a manually published tag, release, or asset.

The Windows workflow pins Flutter 3.47.9 (Dart 3.13.7) and Inno Setup 6.7.1, and requires the checked-in dependency lock. The Windows runner label is pinned to the Visual Studio 2026 image family, not a fully immutable image. Build ZIP/installer timestamps and image updates mean this is not a byte-for-byte reproducibility claim.

## Stable qualification

### Build evidence (Windows 10 and Windows 11)

- [ ] Record Flutter version, Dart version, Windows build number, architecture and commit SHA.
- [ ] `flutter doctor -v` confirms Windows C++ toolchain.
- [ ] `tool/check_windows.ps1` passes `flutter analyze`, `flutter test` and `flutter build windows --release`.
- [ ] `tool/package_windows.ps1 -RequireInstaller` builds portable ZIP and Inno Setup EXE.
- [ ] `tool/verify_release.ps1` validates SHA-256 checksums for every artifact.
- [ ] CI verifies both listed package hashes and checks that every portable file matches the compiled Release bundle.
- [ ] Portable archive is unpacked on a clean Windows machine and starts with DLL/data directory included.
- [ ] Windows CI runs a clean install in a temporary directory, verifies every installed application file against the build, and checks that uninstall leaves no files in that directory.
- [ ] The validation workflow overwrites archived main build 98 (run 49075647516) in its registered directory, verifies the installed candidate, observes its window, and checks that a synthetic Windows profile file survives upgrade and uninstall. Refresh the archived baseline before its artifact expires. This does not exercise a real Jellyfin login or resume.
- [ ] Installer launches, upgrades and uninstalls on a user machine; check shortcuts and that existing settings and Jellyfin login are preserved on upgrade.

### Jellyfin integration (record server version and any proxy)

- [ ] Live Jellyfin 12.4 check accepts a token read through the build 98 session keys, confirms that a stale card is resumed at the server's reported position, and reads original MP4 bytes. It also checks picture-preset round trip against a test storage backend. This does not open the Windows renderer or test real Windows credential migration.
- [ ] Correct credentials connect; invalid credentials show authentication error.
- [ ] HTTP and HTTPS including reverse-proxy base paths tested. HTTPS certificate validation remains enabled.
- [ ] Movie direct play, video transcode, resume position, progress report and stop report tested.
- [ ] TV episodes: seasons, next up, auto-advance and progress tested.
- [ ] Music: album playback, app-wide mini player, queue, repeat/shuffle and sign-out tested.
- [ ] Audio track selection, external subtitle, embedded subtitles and subtitle switching tested.
- [ ] Search results from server, paging, request cancellation/races and retries tested.
- [ ] Token cleared on logout / actual auth expiration, but kept on transient disconnection.
- [ ] Network interrupted during playback, failed media source, server 503/429 and restart tested.

### Media compatibility: list hardware, driver and results

- [ ] H.264/AAC 1080p
- [ ] HEVC 4K 8/10-bit
- [ ] AV1 content where supported
- [ ] HDR10 and SDR tone mapping (capture actual output behavior)
- [ ] Dolby Vision (mark explicitly unsupported if not verified)
- [ ] Dolby/other multi-channel audio and audio-subtitle synchronization

### RC14 playback and real-hardware checks

- [ ] Check embedded chapters on two versions of one item; a no-chapter file and a transcode must not reuse stale chapter timings.
- [ ] Verify manual Intro/Outro with a single-version item that already exposes segments on Jellyfin Web; verify no auto-skip.
- [ ] Compare hover/drag thumbnails with the same version in Jellyfin Web, including a version without Trickplay.
- [ ] Enable two known text subtitle tracks on direct play; turning off the second or switching items must not affect the new primary.
- [ ] Record real display and audio endpoint behavior separately from mpv readback (including HDR, SDR refresh restoration and HDMI passthrough as applicable).

### Release readiness

- [ ] Binary antivirus scan, publisher signature and Windows SmartScreen reputation plan.
- [ ] Privacy and security review of token handling, network origins and logs.
- [ ] Release notes, known limitations and support contact finalized.
- [ ] At least one owner signs off the release test report for this exact stable version.

## Binary distribution

- [ ] Verify rights-holder approval for the application license and the distribution plan for the combined libmpv build. The project is now [GPL-3.0-only](LICENSE); that is not clearance for the exact combined binary or historical packages.
- [ ] Make complete Corresponding Source available for the exact shipped libmpv build; verify all linked source revisions, patches and build inputs and link the verified source next to the release downloads.
- [ ] Match the ANGLE archive's notices and Microsoft redistributable terms to the exact native files shipped.
- [ ] Confirm the license texts and native DLL checksum manifest survive both portable packaging and installation. See [third-party notices](THIRD_PARTY_NOTICES.md).

**Evidence rule:** CI package and installer smoke tests do not prove interactive setup, upgrades, playback or attached-device compatibility. Record the exact build and machine for those checks before signing off.
