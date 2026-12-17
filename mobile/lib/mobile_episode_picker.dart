import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

import 'mobile_player_panel.dart';

Future<JellyfinItem?> showMobileEpisodes(
  BuildContext context, {
  required Future<List<JellyfinItem>> episodes,
  required String activeId,
  MobilePlayerAnchor? anchor,
}) =>
    showMobilePlayerPanel<JellyfinItem>(
      context,
      title: '选择剧集',
      anchor: anchor,
      icon: Icons.playlist_play_rounded,
      builder: (sheet) => FutureBuilder<List<JellyfinItem>>(
        future: episodes,
        builder: (_, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(18),
              child: LinearProgressIndicator(minHeight: 2),
            );
          }
          if (snapshot.hasError) {
            return const ListTile(dense: true, title: Text('未能读取剧集，请稍后重试'));
          }
          final items = sortEpisodes(snapshot.data ?? const []);
          if (items.isEmpty) {
            return const ListTile(dense: true, title: Text('此剧没有可选剧集'));
          }
          return ListView.builder(
            primary: false,
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(5, 0, 5, 8),
            itemCount: items.length,
            itemBuilder: (_, i) {
              final item = items[i];
              final active = item.id == activeId;
              return ListTile(
                key: ValueKey('choose-episode-${item.id}'),
                dense: true,
                minTileHeight: 44,
                minLeadingWidth: 18,
                selected: active,
                enabled: !active,
                leading: Icon(active ? Icons.play_arrow : Icons.tv_outlined),
                title: Text(item.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(item.subtitle),
                trailing: active ? const Text('当前播放') : null,
                onTap: active ? null : () => Navigator.pop(sheet, item),
              );
            },
          );
        },
      ),
    );
