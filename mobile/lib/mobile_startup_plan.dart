import 'mobile_startup_failure.dart';

enum MobileDecoderChoice {
  auto('自动'),
  hardware('硬解'),
  software('软解');

  const MobileDecoderChoice(this.label);
  final String label;

  String get storedValue => 'v2:$name';

  static MobileDecoderChoice fromStoredValue(String? value) => switch (value) {
        'v2:hardware' => hardware,
        'software' || 'v2:software' => software,
        _ => auto,
      };
}

enum MobileStartupPlayer {
  media3('Media3'),
  mpv('libmpv');

  const MobileStartupPlayer(this.label);
  final String label;
}

typedef MobileStartupAttempt = ({
  MobileStartupPlayer player,
  bool software,
  MobileStartupIssue? failure,
});

class MobileStartupPlan<Output> {
  MobileStartupPlan({
    required this.choice,
    required this.pictureProcessing,
    required this.current,
    required this.select,
    required this.start,
    required this.onSoftwareRetry,
  });

  final MobileDecoderChoice choice;
  final bool pictureProcessing;
  final bool Function() current;
  final Future<Output?> Function(MobileStartupPlayer player, bool software)
      select;
  final Future<MobileStartupIssue?> Function(
    MobileStartupPlayer player,
    bool software,
    Output output,
  ) start;
  final void Function() onSoftwareRetry;
  final _attempts = <MobileStartupAttempt>[];
  List<MobileStartupAttempt> get attempts => List.unmodifiable(_attempts);

  late final Future<MobileStartupIssue?> _result = _run();

  Future<MobileStartupIssue?> run() => _result;

  Future<MobileStartupIssue?> _run() async {
    const left = (
      kind: MobileStartupFailure.pageLeft,
      message: '已离开播放页',
    );
    MobileStartupIssue? failure;
    for (final player in [
      if (!pictureProcessing) MobileStartupPlayer.media3,
      MobileStartupPlayer.mpv,
    ]) {
      MobileStartupIssue? hardwareFailure;
      for (final software in [
        if (choice != MobileDecoderChoice.software) false,
        if (choice != MobileDecoderChoice.hardware) true,
      ]) {
        if (!current()) return left;
        if (software &&
            hardwareFailure != null &&
            !softwareMayHelp(hardwareFailure.kind)) {
          break;
        }
        final output = await select(player, software);
        if (!current()) return left;
        if (output == null) continue;
        if (software && hardwareFailure != null) onSoftwareRetry();

        failure = await start(player, software, output);
        _attempts.add((player: player, software: software, failure: failure));
        if (failure?.kind == MobileStartupFailure.readError) return failure;
        if (failure?.kind == MobileStartupFailure.pageLeft || !current()) {
          return left;
        }
        if (failure == null) return null;
        hardwareFailure = failure;
      }
    }
    return failure ??
        (
          kind: MobileStartupFailure.outputChainUnavailable,
          message: '没有可用的原片解码和输出路径。',
        );
  }

  String describeFailure(MobileStartupIssue failure) {
    if (_attempts.isEmpty) return failure.message;
    return [
      if (failure.kind == MobileStartupFailure.readError) '无法读取当前原片。',
      for (final (index, attempt) in _attempts.indexed)
        '${index + 1}. ${attempt.player.label} ${attempt.software ? '软解' : '硬解'}'
            ' — ${attempt.failure?.message ?? '已通过首帧验收'}',
    ].join('\n');
  }
}
