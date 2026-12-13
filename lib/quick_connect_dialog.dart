import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'jellyfin_api.dart';

class QuickConnectDialog extends StatefulWidget {
  const QuickConnectDialog({super.key, required this.api});

  final JellyfinApi api;

  @override
  State<QuickConnectDialog> createState() => _QuickConnectDialogState();
}

class _QuickConnectDialogState extends State<QuickConnectDialog> {
  static const _pollDelay = Duration(seconds: 2);
  static const _validity = Duration(minutes: 10);
  Timer? _pollTimer, _expireTimer;
  QuickConnectChallenge? _challenge;
  final _age = Stopwatch();
  bool _starting = true, _redeeming = false, _networkInterrupted = false;
  bool _cancelled = false;
  String? _error;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  bool _active(int attempt) =>
      mounted &&
      !_cancelled &&
      attempt == _attempt &&
      ModalRoute.of(context)?.isCurrent != false;

  Future<void> _start() async {
    _pollTimer?.cancel();
    _expireTimer?.cancel();
    final attempt = ++_attempt;
    setState(() {
      _starting = true;
      _redeeming = false;
      _networkInterrupted = false;
      _error = null;
      _challenge = null;
    });
    try {
      final challenge = await widget.api.beginQuickConnect();
      if (!_active(attempt)) return;
      _age
        ..reset()
        ..start();
      setState(() {
        _challenge = challenge;
        _starting = false;
      });
      _expireTimer = Timer(_validity, () => _expire(attempt));
      _schedulePoll(attempt, challenge);
    } on JellyfinApiException catch (e) {
      _fail(attempt, e.message);
    } catch (_) {
      _fail(attempt, '未能生成连接码，请重试或使用账号密码');
    }
  }

  void _expire(int attempt) => _fail(attempt, '连接码已过期，请重新生成');

  void _fail(int attempt, String message) {
    if (!_active(attempt)) return;
    ++_attempt;
    _pollTimer?.cancel();
    _expireTimer?.cancel();
    setState(() {
      _starting = false;
      _redeeming = false;
      _challenge = null;
      _error = message;
    });
  }

  void _schedulePoll(int attempt, QuickConnectChallenge challenge) {
    _pollTimer = Timer(_pollDelay, () => unawaited(_poll(attempt, challenge)));
  }

  Future<void> _poll(int attempt, QuickConnectChallenge challenge) async {
    if (!_active(attempt)) return;
    if (_age.elapsed >= _validity) {
      _expire(attempt);
      return;
    }
    try {
      final approved = await widget.api.isQuickConnectApproved(challenge);
      if (!_active(attempt)) return;
      if (!approved) {
        if (_networkInterrupted) setState(() => _networkInterrupted = false);
        _schedulePoll(attempt, challenge);
        return;
      }
      setState(() => _redeeming = true);
      final credentials = await widget.api.redeemQuickConnect(challenge);
      if (!mounted || !_active(attempt)) return;
      _expireTimer?.cancel();
      _cancelled = true;
      Navigator.of(context).pop(credentials);
    } on JellyfinApiException catch (e) {
      if (!_active(attempt)) return;
      if (!_redeeming && e.isRetryable) {
        setState(() => _networkInterrupted = true);
        _schedulePoll(attempt, challenge);
      } else {
        _fail(attempt, _redeeming ? '未能完成登录，请重新生成连接码或使用账号密码' : e.message);
      }
    } catch (_) {
      _fail(attempt, '快速连接未完成，请重新生成连接码');
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _expireTimer?.cancel();
    _age.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('快速连接'),
        content: SizedBox(
          width: 340,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_starting)
                  const Text('正在获取连接码…')
                else if (_error != null)
                  Text(_error!)
                else ...[
                  const Text(
                      '在已登录同一台 Jellyfin 服务器的设备上，打开「设置 → 快速连接」，输入下方连接码并确认。'),
                  const SizedBox(height: 18),
                  Center(
                      child: SelectableText(_challenge!.code,
                          style: const TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 6))),
                  const SizedBox(height: 14),
                  Text(_redeeming
                      ? '已授权，正在登录…'
                      : _networkInterrupted
                          ? '暂时连不上服务器，正在重试…'
                          : '等待授权…'),
                ],
              ]),
        ),
        actions: [
          if (_error != null)
            TextButton(onPressed: _start, child: const Text('重新生成')),
          TextButton(
              onPressed: () {
                _cancelled = true;
                _pollTimer?.cancel();
                _expireTimer?.cancel();
                Navigator.of(context).pop();
              },
              child: const Text('取消')),
        ],
      );
}
