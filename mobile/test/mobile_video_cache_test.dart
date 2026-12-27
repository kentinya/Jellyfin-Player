import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_video_cache.dart';

const mib = AndroidVideoMemory.mib;
AndroidVideoMemory memory(int total, [int headroom = 1600]) =>
    AndroidVideoMemory(total * mib, (headroom + 256) * mib, 256 * mib);

void main() {
  test('uses requested sizes up to the device memory budget', () {
    expect(memory(3072).limitFor(64), isNull);
    expect(memory(3584).limitFor(64), 64 * mib);
    expect(memory(6144).limitFor(1), mib);
    expect(memory(8192).limitFor(256), 256 * mib);
    expect(memory(16384, 400).limitFor(1024), 100 * mib);
    expect(memory(16384, 8192).limitFor(1024), 1024 * mib);
    expect(memory(16384, 255).limitFor(256), isNull);
    expect(memory(16384).limitFor(1025), isNull);
  });

  test('unknown, low-RAM and memory-pressure signals fail closed', () {
    final raw = <String, Object>{
      'totalBytes': 8192 * mib,
      'availableBytes': 1600 * mib,
      'thresholdBytes': 256 * mib,
      'lowRam': false,
      'lowMemory': false,
    };
    expect(AndroidVideoMemory.parse(raw)?.limitFor(128), 128 * mib);
    expect(AndroidVideoMemory.parse({...raw, 'lowRam': true}), isNull);
    expect(AndroidVideoMemory.parse({...raw, 'lowMemory': true}), isNull);
    expect(AndroidVideoMemory.parse({...raw, 'availableBytes': 1}), isNull);
    expect(AndroidVideoMemory.parse({...raw}..remove('lowRam')), isNull);
  });

  test('default, invalid or nonnetwork playback does not probe', () async {
    for (final (size, network) in [(null, true), (1025, true), (64, false)]) {
      final result = await MobileVideoCache.resolve(
        sizeMiB: size,
        isNetworkVideo: network,
        readMemory: () async => throw StateError('unnecessary memory probe'),
      );
      expect(result.status, '默认');
      expect(result.targetBytes, isNull);
    }
  });

  test('reports the requested and effective targets when limited', () async {
    final settings = await MobileVideoCache.resolve(
      sizeMiB: 1024,
      isNetworkVideo: true,
      readMemory: () async => memory(8192),
    );
    expect(settings.status, '内存保护 · 400 MiB（设置为 1024 MiB）');
    expect(settings.targetBytes, 400 * mib);

    final unavailable = await MobileVideoCache.resolve(
      sizeMiB: 1024,
      isNetworkVideo: true,
      readMemory: () async => null,
    );
    expect(unavailable, MobileVideoCache.unavailable);
  });

  test('mpv applies the requested cap even when lower than default', () async {
    final settings = await MobileVideoCache.resolve(
      sizeMiB: 24,
      isNetworkVideo: true,
      readMemory: () async => memory(6144),
    );
    for (final accept in [true, false]) {
      var configured = 32 * mib;
      final writes = <String>[];
      final result = await settings.applyToMpv(
        isCurrent: () => true,
        read: (key) async => '$configured',
        write: (key, value) async {
          writes.add('$key=$value');
          if (accept) configured = int.parse(value);
        },
      );
      expect(writes, ['options/demuxer-max-bytes=${24 * mib}']);
      expect(result.status, accept ? '自定义 · 24 MiB' : '自定义缓存未确认生效');
    }
    await settings.applyToMpv(
      isCurrent: () => false,
      read: (_) async => fail('must not read stale player'),
      write: (_, __) async => fail('must not modify stale player'),
    );
  });
}
