import 'dart:async';

import 'package:media_kit/media_kit.dart';

import 'jellyfin_api.dart';
import 'track_labels.dart';

const httpsVideoTrackTimeout = Duration(seconds: 75);

bool shouldWaitForVideoTracks(PlaybackPlan plan) =>
    !plan.item.isAudio &&
    (plan.videoTrack != null ||
        !plan.tracks.any((track) => track.type == 'Audio'));

bool _hasVideo(Tracks tracks) =>
    tracks.video.any((track) => isRealTrack(track.id));

/// One per open. A cancellation must wake firstWhere even on a silent stream.
class HttpsVideoTrackWait {
  final _events = StreamController<Tracks?>();

  void cancel() {
    if (!_events.isClosed) _events.add(null);
  }

  Future<void> wait(Tracks current, Stream<Tracks> changes) async {
    if (_hasVideo(current)) return;
    final subscription = changes.listen(_events.add, onError: _events.addError);
    try {
      // Use the current Zone's timer so tests can advance a virtual clock.
      // Non-video updates must never restart the deadline.
      await _events.stream
          .firstWhere((tracks) => tracks == null || _hasVideo(tracks))
          .timeout(httpsVideoTrackTimeout, onTimeout: () {
        throw const JellyfinApiException('原片读取超时，未取得视频轨。');
      });
    } finally {
      // Future.timeout does not unsubscribe firstWhere from the source.
      unawaited(subscription.cancel());
      unawaited(_events.close());
    }
  }
}
