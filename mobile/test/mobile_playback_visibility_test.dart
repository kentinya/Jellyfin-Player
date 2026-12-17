import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_playback_visibility.dart';

void main() {
  test('the original decoder can wait for foreground without downgrading',
      () async {
    final visibility = MobilePlaybackVisibility();
    expect(await visibility.whenVisible(), isTrue);
    visibility.hide();
    var woke = false;
    final pending = visibility.whenVisible().then((ready) => woke = ready);
    await Future<void>.delayed(Duration.zero);
    expect(woke, isFalse);
    visibility.hide();
    expect(visibility.revision, 1);
    visibility.show();
    expect(await pending, isTrue);
    visibility.hide();
    expect(visibility.revision, 2);
  });

  test('leaving releases all pending opens instead of reviving them', () async {
    final visibility = MobilePlaybackVisibility()..hide();
    final pending = visibility.whenVisible();
    visibility.close();
    visibility.show();
    expect(await pending, isFalse);
    expect(await visibility.whenVisible(), isFalse);
  });
}
