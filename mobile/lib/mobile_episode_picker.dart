import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/jellyfin_api.dart';

Future<JellyfinItem?> showMobileEpisodes(
  BuildContext context, {
  required Future<List<JellyfinItem>> episodes,
  required String activeId,
}) =>
    showModalBottomSheet<JellyfinItem>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .8,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child:
                    Text('选择剧集', style: Theme.of(sheet).textTheme.titleLarge),
              ),
              Expanded(
                child: FutureBuilder<List<JellyfinItem>>(
                  future: episodes,
                  builder: (_, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return const Center(child: Text('未能读取剧集，请稍后重试'));
                    }
                    final items = sortEpisodes(snapshot.data ?? const []);
                    if (items.isEmpty) {
                      return const Center(child: Text('此剧没有可选剧集'));
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final active = item.id == activeId;
                        return ListTile(
                          key: ValueKey('choose-episode-${item.id}'),
                          selected: active,
                          enabled: !active,
                          leading: Icon(
                              active ? Icons.play_arrow : Icons.tv_outlined),
                          title: Text(item.name),
                          subtitle: Text(item.subtitle),
                          trailing: active ? const Text('当前播放') : null,
                          onTap:
                              active ? null : () => Navigator.pop(sheet, item),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
