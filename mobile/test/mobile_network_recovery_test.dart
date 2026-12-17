import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_network_recovery.dart';

void main() {
  test('only opt into range recovery for normal HTTP(S) originals', () {
    final url = Uri.parse('https://example.test/Videos/id/stream?static=true');
    expect(MobileNetworkRecovery.supports(url, original: true, trial: false),
        isTrue);
    expect(MobileNetworkRecovery.supports(url, original: false, trial: false),
        isFalse);
    expect(MobileNetworkRecovery.supports(url, original: true, trial: true),
        isFalse);
    expect(
        MobileNetworkRecovery.supports(Uri.file('/movie.mkv'),
            original: true, trial: false),
        isFalse);
  });

  test(
      'configures bounded reconnect but leaves stream ends and existing settings alone',
      () async {
    var option = 'multiple_requests=1';
    final applied = await MobileNetworkRecovery.configure(
      read: (_) async => option,
      write: (key, value) async {
        expect(key, MobileNetworkRecovery.option);
        option = value;
      },
      current: () => true,
    );
    expect(applied, isTrue);
    expect(option, contains('multiple_requests=1'));
    expect(option, contains('reconnect=1'));
    expect(option, contains('reconnect_on_network_error=1'));
    expect(option, contains('reconnect_streamed=0'));
    expect(option, contains('reconnect_at_eof=0'));
    expect(option, contains('reconnect_max_retries=5'));
    expect(option, isNot(contains('reconnect_on_http_error')));
  });

  test('does not replace exotic options and checks native readback', () async {
    expect(
        await MobileNetworkRecovery.configure(
          read: (_) async => 'headers=%34%my,header',
          write: (_, __) async => fail('opaque options would be damaged'),
          current: () => true,
        ),
        isFalse);
    expect(
        await MobileNetworkRecovery.configure(
          read: (_) async => '',
          write: (_, __) async {},
          current: () => true,
        ),
        isFalse);
    expect(
        await MobileNetworkRecovery.configure(
          read: (_) async => '',
          write: (_, __) async => fail('leaving must not set options'),
          current: () => false,
        ),
        isFalse);
  });

  test(
      'connection resets are recoverable but credentials and missing videos are not',
      () {
    expect(MobileNetworkRecovery.transientFailure('Connection reset by peer'),
        isTrue);
    expect(MobileNetworkRecovery.transientFailure('tcp: Connection refused'),
        isTrue);
    expect(MobileNetworkRecovery.transientFailure('Network is unreachable'),
        isTrue);
    for (final terminal in [
      'HTTP error 401 Unauthorized',
      '403 Forbidden',
      '404 File not found',
      'Certificate invalid: connection refused',
      'Error while decoding frame',
      'End of file',
    ]) {
      expect(MobileNetworkRecovery.transientFailure(terminal), isFalse);
    }
    expect(
        MobileNetworkRecovery.engineRetry(
            'ffmpeg', 'Will reconnect at 1024 in 1 second(s)'),
        isTrue);
    expect(
        MobileNetworkRecovery.engineRetry(
            'vd', 'Will reconnect at 1024 in 1 second(s)'),
        isFalse);
  });

  test('normal end is not a premature disconnected stream', () {
    expect(
        MobileNetworkRecovery.prematureEnd(
            const Duration(seconds: 20), const Duration(seconds: 30)),
        isTrue);
    expect(
        MobileNetworkRecovery.prematureEnd(
            const Duration(seconds: 30), const Duration(seconds: 30)),
        isFalse);
    expect(MobileNetworkRecovery.prematureEnd(Duration.zero, Duration.zero),
        isFalse);
  });
}
