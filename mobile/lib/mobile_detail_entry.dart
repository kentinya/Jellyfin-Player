import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

/// Everything needed to lay out the details on the first transition frame.
class MobileDetailData {
  const MobileDetailData(this.item, {this.episodes, this.currentEpisodeId});

  final JellyfinItem item;
  final AsyncSnapshot<List<JellyfinItem>>? episodes;
  final String? currentEpisodeId;
}

typedef MobileDetailsBuilder = Widget Function(MobileDetailData);

/// Prepare a detail page on its source screen, never within the incoming page.
class MobileDetailEntry {
  static const _metadataTimeout = Duration(milliseconds: 1200);
  static const _episodeTimeout = Duration(seconds: 8);
  static const _showAfter = Duration(milliseconds: 300);
  static const _minimumVisible = Duration(milliseconds: 160);

  final _loading = ValueNotifier(false);
  Completer<void>? _pending;

  Future<void> open(
    BuildContext context, {
    required JellyfinApi api,
    required JellyfinItem item,
    required ValueChanged<MobileDetailData> show,
    bool openParentSeries = false,
  }) async {
    cancel();
    final seriesId = item.seriesId?.trim();
    final useParent = openParentSeries &&
        item.type == 'Episode' &&
        seriesId != null &&
        seriesId.isNotEmpty;
    if (!useParent && item.type != 'Series') {
      show(MobileDetailData(item));
      return;
    }
    final origin = ModalRoute.of(context);
    final pending = _pending = Completer<void>();
    final held = Completer<void>();
    Timer? hold;
    final delay = Timer(_showAfter, () {
      hold = Timer(_minimumVisible, held.complete);
      _loading.value = true;
    });

    try {
      final target = useParent
          ? JellyfinItem(
              id: seriesId,
              name: item.seriesName?.trim().isNotEmpty == true
                  ? item.seriesName!
                  : '剧集',
              type: 'Series',
            )
          : item;
      // When opening a parent series from Home, both requests run in parallel.
      final header = useParent
          ? _loadHeader(api, target, pending.future)
          : Future.value(target);
      final episodes = await _loadEpisodes(api, target.id, pending.future);
      final details = await header;
      delay.cancel();
      if (hold != null) await Future.any([held.future, pending.future]);
      if (identical(_pending, pending) &&
          context.mounted &&
          origin?.isCurrent == true) {
        show(MobileDetailData(
          details,
          episodes: episodes,
          currentEpisodeId: useParent ? item.id : null,
        ));
      }
    } finally {
      delay.cancel();
      hold?.cancel();
      if (identical(_pending, pending)) cancel();
    }
  }

  Future<JellyfinItem> _loadHeader(
      JellyfinApi api, JellyfinItem fallback, Future<void> cancelled) async {
    try {
      final found = await _read(
          () => api.fetchItem(fallback.id), cancelled, _metadataTimeout);
      if (found != null && found.id == fallback.id && found.type == 'Series') {
        return found;
      }
    } catch (_) {
      // The fallback still lets the user browse and play the episodes.
    }
    return fallback;
  }

  Future<AsyncSnapshot<List<JellyfinItem>>> _loadEpisodes(
      JellyfinApi api, String id, Future<void> cancelled) async {
    try {
      final episodes = await _read(
          () => api.fetchSeriesEpisodes(id), cancelled, _episodeTimeout);
      return AsyncSnapshot.withData(ConnectionState.done, episodes ?? const []);
    } catch (error) {
      return AsyncSnapshot.withError(ConnectionState.done, error);
    }
  }

  Future<T?> _read<T>(Future<T> Function() load, Future<void> cancelled,
          Duration timeout) =>
      Future.any<T?>([
        Future<T?>.sync(load),
        cancelled.then<T?>((_) => null),
      ]).timeout(timeout);

  void cancel() {
    _pending?.complete();
    _pending = null;
    _loading.value = false;
  }

  void dispose() {
    cancel();
    _loading.dispose();
  }

  Widget withProgress(Widget child, {double top = 0}) => Stack(
        fit: StackFit.expand,
        children: [
          child,
          Positioned(
            top: top,
            left: 0,
            right: 0,
            child: ValueListenableBuilder<bool>(
              valueListenable: _loading,
              builder: (context, loading, _) => loading
                  ? const IgnorePointer(
                      child: LinearProgressIndicator(
                        key: ValueKey('mobile-detail-entry-loading'),
                        semanticsLabel: '正在加载剧集',
                        minHeight: 2,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      );
}
