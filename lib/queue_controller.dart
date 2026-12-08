import 'dart:math';

enum RepeatMode { off, all, one }

/// Pure playback queue policy, independent of platform and media_kit.
/// Index history is maintained for predictable Previous in shuffle mode.
class MusicQueueController {
  final int length;
  final Random _random;
  int index;
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.off;
  final List<int> _history = [];

  MusicQueueController({required this.length, this.index = 0, Random? random})
      : assert(length > 0), assert(index >= 0 && index < length),
        _random = random ?? Random();

  bool get canGoPrevious => _history.isNotEmpty || index > 0;
  bool get canGoNext => length > 1 || repeat != RepeatMode.off;

  int? next({bool completed = false}) {
    if (completed && repeat == RepeatMode.one) return index;
    if (length == 1) return repeat == RepeatMode.all ? index : null;
    final int nextIndex;
    if (shuffle) {
      nextIndex = (index + 1 + _random.nextInt(length - 1)) % length;
    } else if (index < length - 1) {
      nextIndex = index + 1;
    } else if (repeat == RepeatMode.all) {
      nextIndex = 0;
    } else {
      return null;
    }
    _history.add(index);
    index = nextIndex;
    return index;
  }

  int? previous() {
    if (_history.isNotEmpty) {
      index = _history.removeLast();
      return index;
    }
    if (index > 0) return --index;
    return null;
  }

  void select(int selected) {
    RangeError.checkValueInInterval(selected, 0, length - 1, 'selected');
    if (selected == index) return;
    _history.add(index);
    index = selected;
  }
}
