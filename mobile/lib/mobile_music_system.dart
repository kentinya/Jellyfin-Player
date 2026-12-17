import 'dart:async';

import 'package:flutter/services.dart';

enum MobileMusicAccess { background, foreground, denied }

enum MobileMusicAction {
  play,
  pause,
  next,
  previous,
  stop,
  serviceStopped,
  focusTransientLoss,
  focusGain,
  focusLoss,
}

abstract interface class MusicNetworkStream {
  bool get networkStream;
}

typedef MobileMusicCommand = ({int owner, MobileMusicAction action});

abstract interface class MobileMusicSystem {
  Stream<MobileMusicCommand> get commands;
  Future<MobileMusicAccess> acquire(int owner);
  Future<void> publish(int owner, MobileMusicSnapshot snapshot);
  Future<void> release(int owner);
}

class MobileMusicSnapshot {
  const MobileMusicSnapshot({
    required this.title,
    required this.artist,
    required this.duration,
    required this.position,
    required this.playing,
    required this.loading,
    required this.hasTrack,
    required this.previous,
    required this.next,
    this.focusResumePending = false,
    this.networkStream = false,
  });
  final String? title, artist;
  final Duration duration, position;
  final bool playing, loading, hasTrack, previous, next;
  final bool focusResumePending, networkStream;

  Map<String, Object> arguments(int owner) => {
        'owner': owner,
        'title': title ?? '',
        'artist': artist ?? '',
        'duration': duration.inMilliseconds,
        'position': position.inMilliseconds,
        'playing': playing,
        'loading': loading,
        'hasTrack': hasTrack,
        'previous': previous,
        'next': next,
        'focusResumePending': focusResumePending,
        'networkStream': networkStream,
      };
}

/// Control-only bridge. The Android service never owns a second player,
/// Jellyfin URL, auth token or playlist.
class AndroidMobileMusicSystem implements MobileMusicSystem {
  AndroidMobileMusicSystem(this.channel) {
    channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method != 'command' ||
          args is! Map ||
          args['owner'] is! int ||
          (args['owner'] as int) <= 0) {
        return;
      }
      for (final action in MobileMusicAction.values) {
        if (action.name == args['action']) {
          _events.add((owner: args['owner'] as int, action: action));
          return;
        }
      }
    });
  }

  static final shared = AndroidMobileMusicSystem(
    const MethodChannel('app.jellyfincinema/music_system'),
  );

  final MethodChannel channel;
  final _events = StreamController<MobileMusicCommand>.broadcast();

  @override
  Stream<MobileMusicCommand> get commands => _events.stream;

  @override
  Future<MobileMusicAccess> acquire(int owner) async {
    try {
      return switch (await channel.invokeMethod<String>('acquire',
          {'owner': owner}).timeout(const Duration(milliseconds: 800))) {
        'background' => MobileMusicAccess.background,
        'denied' => MobileMusicAccess.denied,
        _ => MobileMusicAccess.foreground,
      };
    } catch (_) {
      // A broken service must not prevent ordinary foreground music.
      return MobileMusicAccess.foreground;
    }
  }

  @override
  Future<void> publish(int owner, MobileMusicSnapshot snapshot) async {
    try {
      await channel.invokeMethod<void>('publish', snapshot.arguments(owner));
    } catch (_) {
      // Playback never waits for a notification update.
    }
  }

  @override
  Future<void> release(int owner) async {
    try {
      await channel.invokeMethod<void>('release', {'owner': owner});
    } catch (_) {
      // The service also closes when its Flutter engine detaches.
    }
  }
}
