import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/windows_video_handoff.dart';

void main() {
  test('keeps the playback route opaque until the Windows host attaches',
      () async {
    final host = Completer<bool>();
    var exposed = false;
    final handoff = attachWindowsVideoHost(
      attach: () => host.future,
      canReveal: () => true,
      reveal: () => exposed = true,
    );

    expect(exposed, isFalse);
    host.complete(true);
    expect(await handoff, isTrue);
    expect(exposed, isTrue);
  });

  test('failed attach or a closed route never exposes the desktop', () async {
    for (final attached in [false, true]) {
      final host = Completer<bool>();
      var active = true;
      final handoff = attachWindowsVideoHost(
        attach: () => host.future,
        canReveal: () => active,
        reveal: () => fail('No transparent frame should be requested'),
      );
      if (attached) active = false;
      host.complete(attached);
      expect(await handoff, isFalse);
    }
  });

  test('on return or fallback, paints the cover before detaching', () async {
    final frame = Completer<void>();
    final steps = <String>[];
    final handoff = detachWindowsVideoHost(
      cover: () => steps.add('opaque'),
      afterFrame: () => frame.future,
      detach: () async => steps.add('detach'),
    );

    expect(steps, ['opaque']);
    frame.complete();
    await handoff;
    expect(steps, ['opaque', 'detach']);
  });

  test('covered Windows return does not wait for native detach', () async {
    final frame = Completer<void>();
    final native = Completer<void>();
    var started = false;
    final handoff = detachWindowsVideoHost(
      cover: () {},
      afterFrame: () => frame.future,
      detach: () {
        started = true;
        return native.future;
      },
      waitForDetach: false,
    );
    expect(started, isFalse);
    frame.complete();
    await handoff;
    expect(started, isTrue);
    expect(native.isCompleted, isFalse);
    native.complete();
  });
}
