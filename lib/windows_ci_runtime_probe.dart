// Verification-branch entrypoint for an actual Windows Flutter texture.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_hdr/media_kit_hdr.dart';

Future<void> runWindowsCiRuntimeProbe() async {
  final env = Platform.environment;
  final result = File(env['CINEMA_CI_PROBE_RESULT']!);
  Player? player;
  HdrVideoController? hdr;
  final useD3d = env['CINEMA_CI_PROBE_OUTPUT'] == 'd3d11';
  try {
    MediaKit.ensureInitialized(libmpv: env['CINEMA_CI_PROBE_DLL']!);
    final engine = player = Player();
    final texture = useD3d
        ? null
        : VideoController(
            engine,
            configuration: const VideoControllerConfiguration(hwdec: 'no'),
          );
    if (useD3d) {
      hdr = HdrVideoController(engine, attachOptions: [
        ...defaultHdrAttachOptions(platform: TargetPlatform.windows)
            .where((option) => option.$1 != 'hwdec'),
        ('hwdec', 'no'),
        ('d3d11-warp', 'yes'),
      ]);
    }
    runApp(MaterialApp(
      home: Scaffold(
        backgroundColor: useD3d ? Colors.transparent : null,
        body: Center(
          child: SizedBox(
            width: 640,
            height: 360,
            child: texture != null
                ? Video(controller: texture, controls: NoVideoControls)
                : HdrVideo(
                    controller: hdr!,
                    wakelock: false,
                    pauseUponEnteringBackgroundMode: false),
          ),
        ),
      ),
    ));
    final frame = texture?.waitUntilFirstFrameRendered;
    await WidgetsBinding.instance.endOfFrame;
    if (hdr != null && await hdr.attach() != HdrAttachResult.attached) {
      throw StateError('The D3D11 surface plugin could not attach');
    }
    await engine.setVolume(0);
    await engine.open(Media(env['CINEMA_CI_PROBE_MEDIA']!));
    if (frame != null) {
      await frame.timeout(const Duration(seconds: 15));
    } else if (await hdr!.awaitVideoOutput() != HdrOutputStart.started) {
      throw StateError('Native D3D11 output did not start');
    }
    await engine.pause();
    final native = engine.platform as NativePlayer;
    final format = await native.getProperty('video-params/pixelformat');
    final renderer = await native.getProperty('current-vo');
    final bytes = await engine.screenshot(format: 'image/png');
    final picture = bytes == null ? null : image.decodePng(bytes);
    if (picture == null || picture.width < 100 || picture.height < 50) {
      throw StateError('No rendered video picture');
    }
    final dark = picture.getPixel(picture.width ~/ 4, picture.height ~/ 2);
    final bright =
        picture.getPixel(picture.width * 3 ~/ 4, picture.height ~/ 2);
    final difference = bright.r.toDouble() - dark.r.toDouble();
    if (difference < 100 || renderer != (useD3d ? 'gpu-next' : 'libmpv')) {
      throw StateError(
          'Texture frame or renderer invalid: $difference / $renderer');
    }
    await result.writeAsString(
        jsonEncode({
          'ok': true,
          'pixelFormat': format,
          'renderer': renderer,
          'testOutput': useD3d ? 'D3D11/WARP (software)' : 'Flutter texture',
          'imageWidth': picture.width,
          'imageHeight': picture.height,
          'redChannelDifference': difference,
        }),
        flush: true);
  } catch (error, stack) {
    await result.writeAsString(
        jsonEncode({
          'ok': false,
          'error': '$error',
          'stack': '$stack',
        }),
        flush: true);
  } finally {
    if (env['CINEMA_CI_PROBE_SNAPSHOT'] == '1') {
      // Keep native modules mapped for the external evidence collector.
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await hdr?.detach();
    await player?.dispose();
  }
}
