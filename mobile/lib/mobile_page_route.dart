import 'package:flutter/material.dart';
import 'package:jellyfin_universal_player/cinema_glass.dart';

/// A video surface cannot be carried through Android's page snapshots. Show
/// an opaque background immediately, even while the playback view resizes.
class MobileVideoRoute<T> extends PageRouteBuilder<T> {
  MobileVideoRoute({required WidgetBuilder page})
      : super(
          allowSnapshotting: false,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (context, _, __) =>
              ColoredBox(color: Colors.black, child: page(context)),
        );
}

/// Keep the old page fully painted under the incoming slide. In particular,
/// don't use Android's default outgoing fade or snapshot for settings pages.
Future<T?> pushMobilePage<T>(BuildContext context, WidgetBuilder page) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context).push<T>(PageRouteBuilder<T>(
    allowSnapshotting: false,
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
    reverseTransitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
    pageBuilder: (context, _, __) => page(context),
    transitionsBuilder: (context, animation, _, child) {
      if (reduceMotion) return child;
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return ClipRect(
        child: FadeTransition(
          key: const ValueKey('mobile-page-transition'),
          opacity: progress,
          child: SlideTransition(
            position: progress.drive(
              Tween(begin: const Offset(.035, 0), end: Offset.zero),
            ),
            textDirection: Directionality.of(context),
            child: child,
          ),
        ),
      );
    },
  ));
}

Future<void> pushMobileMediaDetails(
  BuildContext context, {
  required String title,
  required WidgetBuilder details,
}) =>
    Navigator.of(context).push<void>(MobileMediaDetailRoute(
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      page: (page) => Scaffold(
        appBar: cinemaPageBar(page, title),
        body: SafeArea(top: false, child: Builder(builder: details)),
      ),
    ));

/// Move an opaque page as one layer; don't cross-fade it with the library.
class MobileMediaDetailRoute extends PageRouteBuilder<void> {
  MobileMediaDetailRoute({
    required WidgetBuilder page,
    required bool reduceMotion,
  }) : super(
          allowSnapshotting: false,
          transitionDuration: reduceMotion ? Duration.zero : _detailEntrance,
          reverseTransitionDuration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 190),
          pageBuilder: (context, _, __) => page(context),
          transitionsBuilder: (_, animation, __, child) => reduceMotion
              ? child
              : _detailSlide(
                  animation,
                  const ValueKey('mobile-detail-route-slide'),
                  child,
                ),
        );
}

const _detailEntrance = Duration(milliseconds: 240);

Widget _detailSlide(Animation<double> animation, Key key, Widget child) =>
    ClipRect(
      child: SlideTransition(
        key: key,
        position: animation.drive(
          Tween(begin: const Offset(.06, 0), end: Offset.zero)
              .chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: RepaintBoundary(child: child),
      ),
    );

/// Inline detail panes share the same motion without fading the pane surface.
class MobileInlineMediaDetails extends StatefulWidget {
  const MobileInlineMediaDetails({super.key, required this.child});
  final Widget child;

  @override
  State<MobileInlineMediaDetails> createState() =>
      _MobileInlineMediaDetailsState();
}

class _MobileInlineMediaDetailsState extends State<MobileInlineMediaDetails>
    with SingleTickerProviderStateMixin {
  late final _animation =
      AnimationController(duration: _detailEntrance, vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
    } else if (_animation.isDismissed) {
      _animation.forward();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _detailSlide(
        _animation,
        const ValueKey('mobile-inline-detail-slide'),
        widget.child,
      );
}
