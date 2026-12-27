import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'fullscreen_controller.dart';

/// Lays out the caption and the navigator together using the same viewport
/// metrics. Keep the navigator in the same child slot even without chrome.
class DesktopWindowFrame extends StatelessWidget {
  const DesktopWindowFrame({
    super.key,
    required this.chrome,
    required this.footer,
    required this.child,
    this.caption,
    this.windowDragRegion,
  });

  final ValueListenable<WindowChrome> chrome;
  final Widget? caption, windowDragRegion;
  final Widget footer, child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: chrome,
        builder: (context, state, _) {
          final visible = state.visibleAt(MediaQuery.sizeOf(context));
          final showCaption = visible && caption != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  SizedBox(
                    height: showCaption ? desktopWindowCaptionHeight : 0,
                    child: showCaption ? caption : null,
                  ),
                  Expanded(child: child),
                  if (visible) footer,
                ],
              ),
              if (visible && windowDragRegion != null)
                Positioned(
                  top: 0,
                  left: 64,
                  right: 64,
                  height: 14,
                  child: windowDragRegion!,
                ),
            ],
          );
        },
      );
}
