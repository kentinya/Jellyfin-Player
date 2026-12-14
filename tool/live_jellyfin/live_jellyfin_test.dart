import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:jellyfin_universal_player/jellyfin_api.dart';
import 'package:jellyfin_universal_player/session_store.dart';
import 'package:jellyfin_universal_player/video_picture_preset.dart';
import 'package:jellyfin_universal_player/video_picture_preset_store.dart';
import 'package:jellyfin_universal_player/video_playback_session.dart';

void main() {
  test('real Jellyfin accepts rehydrated auth and supplies the resume point',
      () async {
    final url = Uri.parse(Platform.environment['CINEMA_TEST_URL']!);
    expect(url.scheme, 'http');
    expect(url.host, '127.0.0.1',
        reason: 'Use only the disposable local server');
    expect(url.userInfo, isEmpty);
    final password = Platform.environment['CINEMA_TEST_PASSWORD']!;
    final original = JellyfinApi(deviceId: 'cinema-ci-legacy-session');
    final restarted = JellyfinApi(deviceId: 'cinema-ci-legacy-session');
    addTearDown(original.dispose);
    addTearDown(restarted.dispose);
    original.setServer(url.toString());
    await original.login('Cinema CI', password);
    final storedSession = SavedSession(
      serverUrl: original.baseUrl,
      userId: original.userId!,
      username: original.username!,
      token: original.token!,
    );

    // This is the build 98 on-disk key schema, not a Windows DPAPI test.
    // The token itself came from the real server, not from a stub.
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({
      'jf_server': storedSession.serverUrl,
      'jf_user_id': storedSession.userId,
      'jf_username': storedSession.username,
      'jf_token': storedSession.token,
    });
    final unplayed = (await original.fetchItems(types: 'Movie')).single;
    expect(unplayed.resumeAt, Duration.zero);
    final originalPlan =
        (await original.negotiateSources(unplayed, directPlayOnly: true))
            .single;
    const savedPosition = Duration(seconds: 126);
    await original.reportPlayback('start', originalPlan,
        position: Duration.zero);
    await original.reportPlayback('progress', originalPlan,
        position: savedPosition);
    await original.reportPlayback('stopped', originalPlan,
        position: savedPosition);

    const presetStore = VideoPicturePresetStore();
    await presetStore.save(VideoPicturePreset.balanced);
    const freshPresetStore = VideoPicturePresetStore();
    expect(await freshPresetStore.load(), VideoPicturePreset.balanced);

    final reloaded = (await const SecureSessionStore().load())!;
    restarted.restoreSession(
      serverUrl: reloaded.serverUrl,
      savedToken: reloaded.token,
      savedUserId: reloaded.userId,
      savedUsername: reloaded.username,
    );
    final resume = await restarted.fetchResume();
    expect(resume.single.id, unplayed.id);
    expect(resume.single.resumeAt, savedPosition);

    final playback = VideoPlaybackSession(
      initialItem: unplayed, // Deliberately stale item with no resume point.
      refresh: restarted.refreshPlaybackItem,
      negotiate: (item) =>
          restarted.negotiateSources(item, directPlayOnly: true),
      readPosition: () => Duration.zero,
    );
    var opened = false;
    await playback.start(
      configure: () async {},
      open: ({resumeOverride}) async {
        final request = playback.beginOpen(
          forceTranscode: false,
          resumeOverride: resumeOverride,
        )!;
        expect(request.resume, savedPosition);
        opened = true;
        playback.markOpened();
      },
    );
    expect(opened, isTrue);
    final plan =
        (await restarted.negotiateSources(resume.single, directPlayOnly: true))
            .single;
    expect(plan.supportsDirectPlay, isTrue);
    expect(plan.transcodeUrl, isNull);
    final media = await http.get(plan.directUrl!, headers: {
      ...restarted.mediaHeaders,
      HttpHeaders.rangeHeader: 'bytes=0-63'
    });
    expect(media.statusCode, HttpStatus.partialContent);
    expect(media.bodyBytes.length, 64);
  }, timeout: const Timeout(Duration(seconds: 75)));
}
