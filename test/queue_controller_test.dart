import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_universal_player/queue_controller.dart';

void main() {
  test('sequential queue stops at end', () {
    final queue = MusicQueueController(length: 3);
    expect(queue.next(), 1);
    expect(queue.next(), 2);
    expect(queue.next(completed: true), isNull);
    expect(queue.previous(), 1);
  });

  test('repeat all wraps and previous returns to last track', () {
    final queue = MusicQueueController(length: 3, index: 2);
    queue.repeat = RepeatMode.all;
    expect(queue.next(completed: true), 0);
    expect(queue.previous(), 2);
  });

  test('repeat one affects automatic completion only', () {
    final queue = MusicQueueController(length: 3, index: 1);
    queue.repeat = RepeatMode.one;
    expect(queue.next(completed: true), 1);
    expect(queue.next(), 2);
  });

  test('shuffle never chooses the same track', () {
    final queue = MusicQueueController(length: 4);
    queue.shuffle = true;
    for (var i = 0; i < 50; i++) {
      final previous = queue.index;
      expect(queue.next(), isNot(previous));
    }
  });

  test('explicit queue selection retains previous history', () {
    final queue = MusicQueueController(length: 4, index: 1);
    queue.select(3);
    expect(queue.previous(), 1);
    expect(() => queue.select(4), throwsRangeError);
  });
}
