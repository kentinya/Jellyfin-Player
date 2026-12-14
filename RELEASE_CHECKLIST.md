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
- [ ] Installer installs, launches, upgrades and uninstalls without leaving unexpected files.

## Jellyfin integration (record server version and any proxy)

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

- [ ] Dependencies and licenses reviewed.
- [ ] Binary antivirus scan, publisher signature and Windows SmartScreen reputation plan.
- [ ] Privacy and security review of token handling, network origins and logs.
- [ ] Release notes, known limitations and support contact finalized.
- [ ] At least one owner signs off the release test report before stable 1.0.0.

**Evidence rule:** CI passing package checks does not prove installation, playback or attached-device compatibility. Record the exact build and machine for those checks before signing off.
