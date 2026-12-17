import 'dart:math';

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

  test('shuffle consumes each track once, then stops with repeat off', () {
    final queue = MusicQueueController(length: 4, random: Random(7));
    queue.shuffle = true;
    final order = [
      queue.index,
      for (var i = 0; i < 3; i++) queue.next(completed: true),
    ];
    expect(order, unorderedEquals([0, 1, 2, 3]));
    expect(queue.canGoNext, isFalse);
    expect(queue.next(completed: true), isNull);
    expect(queue.index, order.last);
    expect(queue.previous(), order[2]);
    expect(queue.next(completed: true), isNull);
  });

  test('repeat-all shuffle starts a fresh non-repeating cycle', () {
    final queue = MusicQueueController(length: 4, random: Random(7))
      ..shuffle = true
      ..repeat = RepeatMode.all;
    final firstCycle = [queue.index, for (var i = 0; i < 3; i++) queue.next()];
    final secondCycle = [for (var i = 0; i < 4; i++) queue.next()];
    expect(firstCycle, unorderedEquals([0, 1, 2, 3]));
    expect(secondCycle, unorderedEquals([0, 1, 2, 3]));
    expect(secondCycle.first, isNot(firstCycle.last));
    queue.repeat = RepeatMode.off;
    expect(queue.next(completed: true), isNull);
  });

  test('manual selection and sequential play count as visited in shuffle', () {
    final queue = MusicQueueController(length: 4, random: Random(7));
    expect(queue.next(), 1);
    queue.select(3);
    queue.shuffle = true;
    expect(queue.next(), 2);
    expect(queue.next(), isNull);
  });

  test('repeat one affects completion but does not enable manual next', () {
    final queue = MusicQueueController(length: 1)
      ..shuffle = true
      ..repeat = RepeatMode.one;
    expect(queue.canGoNext, isFalse);
    expect(queue.next(), isNull);
    expect(queue.next(completed: true), 0);
  });

  test('explicit queue selection retains previous history', () {
    final queue = MusicQueueController(length: 4, index: 1);
    queue.select(3);
    expect(queue.previous(), 1);
    expect(() => queue.select(4), throwsRangeError);
  });
}
