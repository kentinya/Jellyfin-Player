import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_format.dart';
import 'package:jellyfin_cinema_mobile/mobile_hdr_sdr.dart';

void main() {
  test('SDR texture uses explicit transfer, gamut, and tone mapping', () async {
    final options = {
      'options/hwdec': 'auto-safe',
      'options/target-prim': 'auto',
      'options/target-trc': 'auto',
      'options/target-peak': 'auto',
      'options/tone-mapping': 'auto',
    };
    final baseline = Map.of(options);
    final session = MobileHdrSdrSession(
        read: (key) async => options[key] ?? '',
        write: (key, value) async {
          options[key] = value;
        });
    expect(await session.prepare(current: () => true), isTrue);
    expect(options, MobileHdrSdrSession.settings);
    expect(await session.restore(), isTrue);
    expect(options, baseline);
  });

  test('ignored renderer option is detected and partial changes are restored',
      () async {
    final options = {
      for (final key in MobileHdrSdrSession.settings.keys) key: 'auto'
    };
    final baseline = Map.of(options);
    final session = MobileHdrSdrSession(
        read: (key) async => options[key] ?? '',
        write: (key, value) async {
          if (key != 'options/target-trc') options[key] = value;
        });
    expect(await session.prepare(current: () => true), isFalse);
    expect(await session.restore(), isTrue);
    expect(options, baseline);
  });

  test('rejects washed-out output, wrong transfer and direct decoder surfaces',
      () {
    bool frame({
      MobileHdrFormat base = MobileHdrFormat.hdr10,
      String gamma = 'pq',
      String pix = 'p010',
      String vo = 'gpu',
      String decoder = 'mediacodec-copy',
      bool soft = false,
      String? target,
    }) =>
        MobileHdrSdrSession.validFrame(
          base: base,
          renderer: vo,
          gamma: gamma,
          pixelFormat: pix,
          activeDecoder: decoder,
          softAllowed: soft,
          targetGamma: target,
        );
    expect(frame(), isTrue);
    expect(frame(base: MobileHdrFormat.hlg, gamma: 'hlg'), isTrue);
    expect(frame(base: MobileHdrFormat.hlg), isFalse);
    expect(frame(gamma: 'bt.1886'), isFalse);
    expect(frame(pix: 'yuv420p'), isFalse);
    expect(frame(vo: 'mediacodec_embed'), isFalse);
    expect(frame(decoder: 'mediacodec'), isFalse);
    expect(frame(target: 'pq'), isFalse);
    expect(frame(decoder: 'no'), isFalse);
    expect(frame(decoder: 'no', soft: true), isTrue);
  });
}
