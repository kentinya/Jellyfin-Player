# Windows V1.0 release-gate checklist

Owner and date must be filled in for each tested build. **An unchecked item is a blocker for the V1.0 stable designation.**

## Build evidence (Windows 10 and Windows 11)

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

## Jellyfin integration (record server version and any proxy)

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

## Media compatibility: list hardware, driver and results

- [ ] H.264/AAC 1080p
- [ ] HEVC 4K 8/10-bit
- [ ] AV1 content where supported
- [ ] HDR10 and SDR tone mapping (capture actual output behavior)
- [ ] Dolby Vision (mark explicitly unsupported if not verified)
- [ ] Dolby/other multi-channel audio and audio-subtitle synchronization

## RC14 playback and real-hardware checks

- [ ] Check embedded chapters on two versions of one item; a no-chapter file and a transcode must not reuse stale chapter timings.
- [ ] Verify manual Intro/Outro with a single-version item that already exposes segments on Jellyfin Web; verify no auto-skip.
- [ ] Compare hover/drag thumbnails with the same version in Jellyfin Web, including a version without Trickplay.
- [ ] Enable two known text subtitle tracks on direct play; turning off the second or switching items must not affect the new primary.
- [ ] Record real display and audio endpoint behavior separately from mpv readback (including HDR, SDR refresh restoration and HDMI passthrough as applicable).

## Publication

- [ ] Review the license and distribution plan for the application and all dependencies, including the combined libmpv distribution.
- [ ] Make complete Corresponding Source available for the exact shipped libmpv build; verify all linked source revisions, patches and build inputs and link the verified source next to the release downloads.
- [ ] Match the ANGLE archive's notices and Microsoft redistributable terms to the exact native files shipped.
- [ ] Confirm the license texts and native DLL checksum manifest survive both portable packaging and installation. See [third-party notices](THIRD_PARTY_NOTICES.md).
- [ ] Binary antivirus scan, publisher signature and Windows SmartScreen reputation plan.
- [ ] Privacy and security review of token handling, network origins and logs.
- [ ] Release notes, known limitations and support contact finalized.
- [ ] At least one owner signs off the release test report before stable 1.0.0.

**Evidence rule:** CI package and installer smoke tests do not prove interactive setup, upgrades, playback or attached-device compatibility. Record the exact build and machine for those checks before signing off.
