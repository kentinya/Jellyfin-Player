import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// One opt-in mpv hook file, staged for this playback only. mpv only receives
/// the app-generated path, never the document URI or the user's filename.
class MobilePictureShader {
  const MobilePictureShader(this.name, this.path, this.release);

  final String name, path;
  final Future<void> Function() release;

  static const maxBytes = 1024 * 1024;
  static const _picker = MethodChannel('app.jellyfincinema/shader_picker');

  static Future<MobilePictureShader?> pick() async {
    final file = await _picker.invokeMapMethod<String, Object?>('pick');
    if (file == null) return null;
    final name = file['name'];
    final data = file['data'];
    if (name is! String || data is! Uint8List) {
      throw const FormatException('Invalid Shader document');
    }
    return stage(name, data);
  }

  static Future<MobilePictureShader> stage(String name, Uint8List data) async {
    if (data.isEmpty || data.length > maxBytes) {
      throw const FormatException('Invalid Shader size');
    }
    final source = utf8.decode(data);
    if (source.contains('\x00') ||
        !RegExp(r'^\s*//!HOOK[ \t]+\S+', multiLine: true).hasMatch(source)) {
      throw const FormatException('Not an mpv Shader hook');
    }
    final directory = await Directory.systemTemp.createTemp('cinema-shader-');
    Future<void> release() async {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // The OS can already have reclaimed the cache.
      }
    }

    try {
      final path = '${directory.path}/hook.glsl';
      await File(path).writeAsString(source, flush: true);
      return MobilePictureShader(name, path, release);
    } catch (_) {
      await release();
      rethrow;
    }
  }
}

/// Use list commands so unrelated mpv shaders are not overwritten. The
/// Android path-list separator is ':' and the staged path never contains it.
Future<bool> changeMobilePictureShader({
  required String path,
  required bool enabled,
  required Future<String> Function(String) read,
  required Future<void> Function(List<String>) command,
}) async {
  if (!path.startsWith('/') || path.contains(':')) return false;
  Future<bool> listed() async =>
      (await read('options/glsl-shaders')).split(':').contains(path);
  if (await listed() != enabled) {
    await command(
        ['change-list', 'glsl-shaders', enabled ? 'append' : 'remove', path]);
  }
  return await listed() == enabled;
}

/// A hook may only be parsed/compiled when its input stage is rendered, for
/// example after playback resumes or the video starts to upscale.
bool isMobilePictureShaderFailure(String prefix, String level, String text) {
  if (level != 'error' && level != 'fatal') return false;
  if (!prefix.startsWith('libmpv_render') &&
      !prefix.startsWith('vo/gpu') &&
      !prefix.startsWith('cplayer/libmpv_render')) {
    return false;
  }
  final message = text.toLowerCase();
  return message.contains('user shader') ||
      message.contains('custom shader') ||
      message.contains('shader compile log (status=0)') ||
      message.contains('shader link log (status=0)') ||
      message.contains('shader compilation failed') ||
      message.contains('failed to compile shader') ||
      message.contains('failed dispatching hook') ||
      message.contains('disabling hooks');
}
