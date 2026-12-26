import 'dart:async';
import 'dart:io' show Platform;
import 'package:cinema_window/cinema_window.dart';
import 'package:window_manager/window_manager.dart';
import 'audio_session.dart';
import 'library_page.dart';
import 'media_detail_page.dart';
import 'cinema_appearance.dart';
import 'cinema_palette.dart';
import 'music_player_bar.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'close_coordinator.dart';
import 'window_close_options.dart';
import 'jellyfin_api.dart';
import 'app_version.dart';
import 'fullscreen_controller.dart';
import 'video_playback_host.dart';
import 'playback_preferences.dart';
import 'video_playback_page.dart';

const _bg = CinemaPalette.background;
const _panel = CinemaPalette.panel;
const _accent = CinemaPalette.accent;
const _line = CinemaPalette.line;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await PlaybackPreferences.restore();
  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(const Size(860, 560));
  await windowManager.setAsFrameless();
  await windowManager.setTitle('Jellyfin Cinema');
  await windowManager.setPreventClose(true);
  runApp(const JellyfinCinemaApp());
}

final audioSession = AudioSession();
final _videoHost = VideoPlaybackHost(stopMusic: audioSession.stop);
Widget _videoPage(JellyfinApi api, JellyfinItem item) =>
    PlaybackPage(host: _videoHost, api: api, item: item);

void _startMusic(JellyfinApi api, JellyfinItem item, List<JellyfinItem> queue) =>
    unawaited(audioSession.start(api, item, queue));

const _detailActions = MediaDetailActions(
  videoPage: _videoPage,
  playMusic: _startMusic,
);

final _cinemaNavigatorKey = GlobalKey<NavigatorState>();

class JellyfinCinemaApp extends StatelessWidget {
  const JellyfinCinemaApp({super.key});
  @override
  Widget build(BuildContext context) => CinemaAppearanceScope(
        child: MaterialApp(
          title: 'Jellyfin Cinema',
          debugShowCheckedModeBanner: false,
          navigatorKey: _cinemaNavigatorKey,
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: _bg,
            colorScheme: ColorScheme.fromSeed(
                seedColor: _accent,
                brightness: Brightness.dark,
                surface: _panel),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: _panel,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _line)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _line)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _accent)),
            ),
          ),
          builder: (context, child) => DesktopOverlay(
            child: DesktopShell(child: child ?? const SizedBox.shrink()),
          ),
          home: LibraryPage(
            openMediaDetails: (api, item) =>
                DetailPage(api: api, item: item, actions: _detailActions),
            openVideo: _videoPage,
            playMusic: _startMusic,
            stopMusic: () => audioSession.stop(),
          ),
        ),
      );
}

/// One continuous application frame shared by all routes.
class DesktopShell extends StatefulWidget {
  final Widget child;
  const DesktopShell({super.key, required this.child});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> with WindowListener {
  bool get fullscreen => cinemaFullscreen.value;
  bool closing = false;
  bool _choosingClose = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    if (Platform.isWindows) CinemaWindow.onTrayExit(_close);
    cinemaFullscreen.addListener(_fullscreenChanged);
    _videoHost.nativeVideoVisible.addListener(_fullscreenChanged);
    unawaited(_syncWindow());
  }

  Future<void> _syncWindow() async {
    try { await cinemaFullscreen.syncNative(); }
    catch (e) { debugPrint('Window state sync failed: $e'); }
  }

  Future<void> _syncFocus(bool focused) async {
    try { await cinemaFullscreen.setForeground(focused); }
    catch (e) { debugPrint('Window focus sync failed: $e'); }
  }

  void _fullscreenChanged() { if (mounted) setState(() {}); }

  Future<void> _close() async {
    if (closing) return;
    closing = true;
    final flushVideo = _videoHost.beginClose();
    await closeCinemaWindow(
      hide: windowManager.hide, destroy: windowManager.destroy,
      flush: [
        PlaybackPreferences.flush,
        if (flushVideo != null) flushVideo,
        if (audioSession.current != null) () async {
          unawaited(audioSession.player.pause().catchError((Object _) {}));
          await audioSession.stop();
        },
      ],
    );
  }

  Future<void> _handleWindowClose() async {
    if (closing || _choosingClose) return;
    if (!Platform.isWindows) {
      await _close();
      return;
    }
    final navigator = _cinemaNavigatorKey.currentState;
    if (navigator == null) {
      await _close();
      return;
    }
    _choosingClose = true;
    try {
      if (fullscreen) await cinemaFullscreen.set(false);
      if (!mounted || closing) return;
      final choice = await showWindowCloseOptions(navigator.context);
      if (!mounted || closing) return;
      if (choice == WindowCloseChoice.tray) await CinemaWindow.hideToTray();
      if (choice == WindowCloseChoice.exit) await _close();
    } catch (error) {
      // Keep the visible app available if the notification area failed.
      if (mounted && !closing) {
        await showDialog<void>(context: navigator.context, builder: (context) =>
          AlertDialog(title: const Text('无法缩到托盘'),
            content: const Text('窗口已保留。你可以关闭此提示后再试，或者选择直接退出。'),
            actions: [TextButton(onPressed: () => Navigator.of(context).pop(),
              child: const Text('确定'))]));
      }
      debugPrint('Close action failed: $error');
    } finally {
      _choosingClose = false;
    }
  }

  @override
  void onWindowClose() => unawaited(_handleWindowClose());

  @override
  void onWindowBlur() => unawaited(_syncFocus(false));

  @override
  void onWindowFocus() => unawaited(_syncFocus(true));

  @override
  void dispose() {
    windowManager.removeListener(this);
    if (Platform.isWindows) CinemaWindow.onTrayExit(null);
    cinemaFullscreen.removeListener(_fullscreenChanged);
    _videoHost.nativeVideoVisible.removeListener(_fullscreenChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CinemaAppearanceScope.of(context).palette;
    final nativeVideo = _videoHost.nativeVideoVisible.value;
    return Material(
      type: nativeVideo ? MaterialType.transparency : MaterialType.canvas,
      color: nativeVideo ? Colors.transparent : palette.canvas,
      child: Column(children: [
        if (!fullscreen)
          SizedBox(
            height: 40,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.canvas,
                border: Border(bottom: BorderSide(color: palette.edge)),
              ),
              child: WindowCaption(
                backgroundColor: palette.canvas,
                brightness: palette.brightness,
                title: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.play_circle_outline_rounded,
                      color: palette.accent, size: 18),
                  const SizedBox(width: 9),
                  Text('Jellyfin Cinema · $appVersion',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: palette.muted)),
                ]),
              ),
            ),
          ),
        Expanded(child: widget.child),
        if (!fullscreen)
          MusicPlayerBar(
              audio: audioSession, navigatorKey: _cinemaNavigatorKey),
      ]),
    );
  }
}
