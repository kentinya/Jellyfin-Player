import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_cache.dart';

const mib = AndroidVideoMemory.mib;
AndroidVideoMemory memory(int total, [int headroom = 1600]) =>
    AndroidVideoMemory(total * mib, (headroom + 256) * mib, 256 * mib);

void main() {
  test('selects a bounded cache using usable RAM and available headroom', () {
    expect(memory(3072).forwardLimit, isNull);
    expect(memory(3584).forwardLimit, 64 * mib);
    expect(memory(6144).forwardLimit, 96 * mib);
    expect(memory(8192).forwardLimit, 128 * mib);
    expect(memory(16384, 400).forwardLimit, 96 * mib);
    expect(memory(16384, 300).forwardLimit, 64 * mib);
    expect(memory(16384, 255).forwardLimit, isNull);
  });

  test('unknown, low-RAM and memory-pressure signals fail closed', () {
    final raw = <String, Object>{
      'totalBytes': 8192 * mib,
      'availableBytes': 1600 * mib,
      'thresholdBytes': 256 * mib,
      'lowRam': false,
      'lowMemory': false,
    };
    expect(AndroidVideoMemory.parse(raw)?.forwardLimit, 128 * mib);
    expect(AndroidVideoMemory.parse({...raw, 'lowRam': true}), isNull);
    expect(AndroidVideoMemory.parse({...raw, 'lowMemory': true}), isNull);
    expect(AndroidVideoMemory.parse({...raw, 'availableBytes': 1}), isNull);
    expect(AndroidVideoMemory.parse({...raw}..remove('lowRam')), isNull);
  });

  test('disabled or nonnetwork playback does not probe or write', () async {
    for (final (enabled, network) in [(false, true), (true, false)]) {
      final result = await MobileVideoCache.prepare(
        enabled: enabled,
        isNetworkVideo: network,
        isCurrent: () => true,
        readMemory: () async => throw StateError('unnecessary memory probe'),
        read: (_) async => throw StateError('unnecessary property read'),
        write: (_, __) async => throw StateError('unnecessary property write'),
      );
      expect(result.status, '默认');
    }
  });

  test('only writes forward cap and requires exact readback', () async {
    for (final accept in [true, false]) {
      var configured = 32 * mib;
      final writes = <String>[];
      final result = await MobileVideoCache.prepare(
        enabled: true,
        isNetworkVideo: true,
        isCurrent: () => true,
        readMemory: () async => memory(6144),
        read: (key) async => '$configured',
        write: (key, value) async {
          writes.add('$key=$value');
          if (accept) configured = int.parse(value);
        },
      );
      expect(writes, ['options/demuxer-max-bytes=${96 * mib}']);
      expect(result.status, accept ? '高码率缓存已应用' : '高码率缓存未确认生效');
    }
  });

  test('does not overwrite a higher limit or write after leaving', () async {
    var current = true;
    final result = await MobileVideoCache.prepare(
      enabled: true,
      isNetworkVideo: true,
      isCurrent: () => current,
      readMemory: () async => memory(6144),
      read: (_) async => '${128 * mib}',
      write: (_, __) async => fail('must not change higher limit'),
    );
    expect(result.status, '保留当前较高上限');
    final stale = await MobileVideoCache.prepare(
      enabled: true,
      isNetworkVideo: true,
      isCurrent: () => current,
      readMemory: () async => memory(6144),
      read: (_) async {
        current = false;
        return '${32 * mib}';
      },
      write: (_, __) async => fail('must not modify stale player'),
    );
    expect(stale.status, '默认');
  });
}
