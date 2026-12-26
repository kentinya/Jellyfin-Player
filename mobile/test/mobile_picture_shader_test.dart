import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_cinema_mobile/mobile_picture_shader.dart';

void main() {
  test('staging uses a generated local path and releases its copy', () async {
    const source = '''
//!HOOK MAIN
//!BIND HOOKED
vec4 hook() { return HOOKED_tex(HOOKED_pos); }
''';
    final shader = await MobilePictureShader.stage(
        'a:name.hook', Uint8List.fromList(utf8.encode(source)));
    addTearDown(shader.release);
    final file = File(shader.path);
    expect(shader.name, 'a:name.hook');
    expect(shader.path, endsWith('/hook.glsl'));
    expect(shader.path, isNot(contains('a:name')));
    expect(await file.readAsString(), source);
    await shader.release();
    expect(await file.exists(), isFalse);
  });

  test('rejects files that are too large, non UTF-8 or not mpv hooks',
      () async {
    final inputs = [
      Uint8List(0),
      Uint8List(MobilePictureShader.maxBytes + 1),
      Uint8List.fromList([255]),
      Uint8List.fromList(utf8.encode('void main() {}')),
    ];
    for (final input in inputs) {
      await expectLater(
          MobilePictureShader.stage('test.glsl', input), throwsFormatException);
    }
  });

  test('changes only the managed list item and verifies mpv readback',
      () async {
    const path = '/cache/managed/hook.glsl';
    final paths = ['/other.glsl'];
    final commands = <List<String>>[];
    var reject = false;
    Future<bool> set(bool enabled) => changeMobilePictureShader(
          path: path,
          enabled: enabled,
          read: (key) async {
            expect(key, 'options/glsl-shaders');
            return paths.join(':');
          },
          command: (args) async {
            commands.add(args);
            if (reject) return;
            if (args[2] == 'append') {
              paths.add(args[3]);
            } else {
              paths.remove(args[3]);
            }
          },
        );
    expect(await set(true), isTrue);
    expect(await set(true), isTrue);
    expect(paths, ['/other.glsl', path]);
    reject = true;
    expect(await set(false), isFalse);
    reject = false;
    expect(await set(false), isTrue);
    expect(paths, ['/other.glsl']);
    expect(commands, [
      ['change-list', 'glsl-shaders', 'append', path],
      ['change-list', 'glsl-shaders', 'remove', path],
      ['change-list', 'glsl-shaders', 'remove', path],
    ]);
  });

  test('only shader failures from a renderer request recovery', () {
    expect(
        isMobilePictureShaderFailure('libmpv_render/libplacebo', 'error',
            'Failed to parse user shader:'),
        isTrue);
    expect(
        isMobilePictureShaderFailure(
            'vo/gpu/opengl', 'error', 'shader compile log (status=0):'),
        isTrue);
    expect(isMobilePictureShaderFailure('file', 'error', 'bad user shader'),
        isFalse);
    expect(
        isMobilePictureShaderFailure(
            'libmpv_render', 'warn', 'Loaded user shader'),
        isFalse);
  });
}
