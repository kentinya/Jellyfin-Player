import 'dart:math';

enum RepeatMode { off, all, one }

/// Pure playback queue policy, independent of platform and media_kit.
/// Previous and explicit selections can revisit tracks; automatic shuffle
/// consumes each queue entry once per cycle.
class MusicQueueController {
  final int length;
  final Random _random;
  int _index;
  int get index => _index;
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.off;
  final List<int> _history = [];
  final Set<int> _visited = {};

  MusicQueueController({required this.length, int index = 0, Random? random})
    : assert(length > 0),
      assert(index >= 0 && index < length),
      _index = index,
      _random = random ?? Random() {
    _visited.add(index);
  }

  bool get canGoPrevious => _history.isNotEmpty || (!shuffle && index > 0);
  bool get canGoNext =>
      repeat == RepeatMode.all ||
      (shuffle ? _visited.length < length : index < length - 1);

  int? next({bool completed = false}) {
    if (completed && repeat == RepeatMode.one) return index;
    if (!canGoNext) return null;
    if (length == 1) return index;
    final int nextIndex;
    if (shuffle) {
      if (_visited.length == length) {
        // Keep the last track out of the first draw so the cycle boundary
        // does not immediately repeat it. It remains eligible later.
        _visited.clear();
        final candidates = List.generate(length - 1, (offset) {
          return offset < index ? offset : offset + 1;
        });
        nextIndex = candidates[_random.nextInt(candidates.length)];
      } else {
        final candidates = [
          for (var candidate = 0; candidate < length; candidate++)
            if (!_visited.contains(candidate)) candidate,
        ];
        nextIndex = candidates[_random.nextInt(candidates.length)];
      }
    } else {
      nextIndex = (index + 1) % length;
    }
    _move(nextIndex);
    return index;
  }

  int? previous() {
    if (_history.isNotEmpty) {
      _index = _history.removeLast();
    } else if (!shuffle && index > 0) {
      _index--;
    } else {
      return null;
    }
    _visited.add(index);
    return index;
  }

  void select(int selected) {
    RangeError.checkValueInInterval(selected, 0, length - 1, 'selected');
    if (selected == index) return;
    _move(selected);
  }

  void _move(int next) {
    _history.add(index);
    _index = next;
    _visited.add(next);
  }
}
