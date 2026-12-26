import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cinema_appearance.dart';
import 'cinema_glass.dart';
import 'desktop_menu_page.dart';
import 'desktop_page_route.dart';
import 'playback_preferences.dart';
import 'video_buffer_profile.dart';

class DesktopSettingsPage extends StatefulWidget {
  const DesktopSettingsPage({
    super.key,
    required this.windows,
    required this.onSignOut,
    this.embedded = false,
  });

  final bool windows, embedded;
  final Future<void> Function() onSignOut;

  @override
  State<DesktopSettingsPage> createState() => _DesktopSettingsPageState();
}

class _DesktopSettingsPageState extends State<DesktopSettingsPage> {
  bool _signingOut = false;

  Future<void> _open(Widget page) async {
    await pushDesktopPage<void>(context, (_) => page);
    if (mounted) setState(() {});
  }

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    try {
      await widget.onSignOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cache = PlaybackPreferences.videoCacheMiB;
    return DesktopMenuPage(
      title: '设置',
      embedded: widget.embedded,
      children: [
        const CinemaSettingsGroup(children: [CinemaAppearanceTile()]),
        CinemaSettingsGroup(children: [
          if (widget.windows) ...[
            _entry(
              '视频音频输出',
              PlaybackPreferences.videoHdmiPassthrough
                  ? 'HDMI 直通已启用'
                  : PlaybackPreferences.videoAudioAccess.label,
              Icons.volume_up_outlined,
              const Color(0xFF4165CF),
              const _VideoAudioPage(),
            ),
            _entry(
              '高码率缓存',
              cache == null ? '默认缓存' : '$cache MiB',
              Icons.storage_outlined,
              const Color(0xFF087E54),
              const _VideoCachePage(),
            ),
          ],
          _entry(
            '硬件解码',
            PlaybackPreferences.hardwareAcceleration ? '已启用' : '已关闭',
            Icons.memory_outlined,
            const Color(0xFF7650AD),
            const _HardwareDecodePage(),
          ),
        ]),
        CinemaSettingsGroup(children: [
          ListTile(
            leading: const CinemaSettingsGlyph(
                Icons.logout_rounded, Color(0xFFBA364B)),
            title: const Text('退出登录'),
            enabled: !_signingOut,
            onTap: _signingOut ? null : _signOut,
          ),
        ]),
      ],
    );
  }

  Widget _entry(String title, String summary, IconData icon, Color color,
          Widget page) =>
      ListTile(
        leading: CinemaSettingsGlyph(icon, color),
        title: Text(title),
        subtitle: Text(summary),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _signingOut ? null : () => _open(page),
      );
}

class _HardwareDecodePage extends StatefulWidget {
  const _HardwareDecodePage();

  @override
  State<_HardwareDecodePage> createState() => _HardwareDecodePageState();
}

class _HardwareDecodePageState extends State<_HardwareDecodePage> {
  @override
  Widget build(BuildContext context) => DesktopMenuPage(
        title: '硬件解码',
        children: [
          CinemaSettingsGroup(children: [
            SwitchListTile(
              title: const Text('启用硬件解码'),
              subtitle: const Text('切换后对新播放生效'),
              value: PlaybackPreferences.hardwareAcceleration,
              onChanged: (value) => setState(
                  () => PlaybackPreferences.hardwareAcceleration = value),
            ),
          ]),
        ],
      );
}

class _VideoAudioPage extends StatefulWidget {
  const _VideoAudioPage();

  @override
  State<_VideoAudioPage> createState() => _VideoAudioPageState();
}

class _VideoAudioPageState extends State<_VideoAudioPage> {
  @override
  Widget build(BuildContext context) => DesktopMenuPage(
        title: '视频音频输出',
        children: [
          CinemaSettingsGroup(children: [
            for (final mode in VideoAudioAccess.values)
              ListTile(
                title: Text(mode.label),
                subtitle: Text(mode == VideoAudioAccess.exclusive
                    ? 'PCM 独占请求；下一次打开视频生效'
                    : 'PCM 共享模式；不切换直通开关'),
                selected: PlaybackPreferences.videoAudioAccess == mode,
                trailing: PlaybackPreferences.videoAudioAccess == mode
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () =>
                    setState(() => PlaybackPreferences.videoAudioAccess = mode),
              ),
            SwitchListTile(
              title: const Text('HDMI 码流直通'),
              subtitle: const Text('仅推荐用于支持的功放或回音壁；下次打开视频生效'),
              value: PlaybackPreferences.videoHdmiPassthrough,
              onChanged: (value) => setState(
                  () => PlaybackPreferences.videoHdmiPassthrough = value),
            ),
          ]),
        ],
      );
}

class _VideoCachePage extends StatefulWidget {
  const _VideoCachePage();

  @override
  State<_VideoCachePage> createState() => _VideoCachePageState();
}

class _VideoCachePageState extends State<_VideoCachePage> {
  final _form = GlobalKey<FormState>();
  final _size = TextEditingController(
    text: PlaybackPreferences.videoCacheMiB?.toString(),
  );

  @override
  void dispose() {
    _size.dispose();
    super.dispose();
  }

  void _save(int? value) {
    PlaybackPreferences.videoCacheMiB = value;
    Navigator.of(context).pop();
  }

  void _submit() {
    if (_form.currentState!.validate()) _save(int.parse(_size.text));
  }

  @override
  Widget build(BuildContext context) => DesktopMenuPage(
        title: '高码率缓存',
        children: [
          CinemaSettingsGroup(children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _form,
                child: TextFormField(
                  controller: _size,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '预读缓存上限（MiB）',
                    helperText: '1–1024 MiB，下次打开视频生效',
                  ),
                  validator: (value) =>
                      VideoBufferProfile.isValid(int.tryParse(value ?? ''))
                          ? null
                          : '请输入 1–1024 的整数',
                  onFieldSubmitted: (_) => _submit(),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                  onPressed: () => _save(null), child: const Text('恢复默认')),
              TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消')),
              FilledButton(onPressed: _submit, child: const Text('保存')),
            ],
          ),
        ],
      );
}
