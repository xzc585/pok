import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'update_service.dart';

const _gold = Color(0xFFE8C66C);

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Only check for updates in the lobby. Never cover an active game or another dialog.
class AppUpdateButton extends StatefulWidget {
  const AppUpdateButton({
    super.key,
    required this.enabled,
    this.createService = UpdateService.new,
  });

  final bool enabled;
  final UpdateService Function() createService;

  @override
  State<AppUpdateButton> createState() => _AppUpdateButtonState();
}

class _AppUpdateButtonState extends State<AppUpdateButton>
    with WidgetsBindingObserver {
  static DateTime? _lastCheck;
  static const _interval = Duration(minutes: 30);
  final _android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  UpdateService? _request;
  String _version = '';

  @override
  void initState() {
    super.initState();
    if (!_android) return;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_check());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _canPrompt) {
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _request?.cancel();
    super.dispose();
  }

  bool get _canPrompt =>
      mounted && widget.enabled && ModalRoute.isCurrentOf(context) == true;

  Future<void> _check({bool manual = false}) async {
    if (_request != null || !_canPrompt) return;
    final service = widget.createService();
    setState(() => _request = service);
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _version = info.version);
      if (!manual &&
          _lastCheck != null &&
          DateTime.now().difference(_lastCheck!) < _interval) {
        return;
      }
      final release = await service.check(int.parse(info.buildNumber));
      if (!_canPrompt) return;
      _lastCheck = DateTime.now();
      if (release == null) {
        if (manual) _message('已是最新版本 v$_version');
        return;
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: !release.force,
        builder: (_) => _UpdateDialog(
          currentVersion: _version,
          release: release,
          createService: widget.createService,
        ),
      );
    } catch (e) {
      debugPrint('update check: $e');
      if (manual && _canPrompt) _message('检查更新失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_android) return const SizedBox.shrink();
    return Center(
      child: TextButton.icon(
        onPressed: widget.enabled && _request == null
            ? () => _check(manual: true)
            : null,
        style: TextButton.styleFrom(foregroundColor: const Color(0xFFB8C9B0)),
        icon: const Icon(Icons.system_update_rounded, size: 17),
        label: Text([
          if (_version.isNotEmpty) 'v$_version',
          _request == null ? '检查更新' : '检查中…',
        ].join('  ·  ')),
      ),
    );
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.currentVersion,
    required this.release,
    required this.createService,
  });

  final String currentVersion;
  final UpdateRelease release;
  final UpdateService Function() createService;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  UpdateService? _download;
  int _received = 0;
  int _total = 0;
  String? _error;
  File? _verified;
  bool _opening = false;

  void _cancel() {
    _download?.cancel();
    _download = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  bool _active(UpdateService task) =>
      mounted && _download == task && ModalRoute.isCurrentOf(context) == true;

  Future<void> _browser() async {
    _cancel();
    setState(() => _opening = true);
    try {
      final opened = await launchUrl(widget.release.apkUrl,
          mode: LaunchMode.externalApplication);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (!opened) throw const FormatException();
      if (!widget.release.force) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开浏览器，请使用应用内更新');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _install() async {
    final release = widget.release;
    final task = widget.createService();
    setState(() {
      _download = task;
      _error = null;
      _received = 0;
      _total = release.sizeBytes;
    });
    try {
      var file = _verified;
      if (file == null || !await file.exists()) {
        final directory = await getTemporaryDirectory();
        if (!_active(task)) return;
        file = await task.download(release, directory, (received, total) {
          if (!_active(task)) return;
          setState(() {
            _received = received;
            _total = total;
          });
        });
      }
      if (!_active(task)) return;
      final valid = await const MethodChannel('pok/update')
          .invokeMethod<bool>('verifyApk', {
        'path': file.path,
        'versionCode': release.versionCode,
      });
      if (!_active(task)) return;
      if (valid != true) {
        _verified = null;
        await file.delete();
        throw const FormatException('安装包签名或版本不符，请重新下载');
      }
      _verified = file;
      setState(() => _opening = true);
      final result = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (!_active(task)) return;
      if (result.type != ResultType.done) {
        _error = '请允许 POK 安装未知应用，然后重试安装';
      }
    } catch (e) {
      if (!_active(task)) return;
      debugPrint('update install: $e');
      _error = switch (e) {
        FormatException() => e.message,
        TimeoutException() => '下载超时，请检查网络后重试',
        FileSystemException() => '无法保存安装包，请检查可用空间',
        _ => _verified == null ? '更新失败，请检查网络后重试' : '无法打开安装程序，请重试',
      };
    } finally {
      if (mounted && _download == task) {
        setState(() {
          _download = null;
          _opening = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final busy = _download != null;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return PopScope(
      canPop: !release.force,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: AlertDialog(
        backgroundColor: const Color(0xFF152F24),
        scrollable: true,
        title: Text('发现新版本 v${release.versionName}',
            style: const TextStyle(color: _gold, fontWeight: FontWeight.w700)),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                [
                  '当前 v${widget.currentVersion}',
                  if (release.sizeBytes > 0) _formatBytes(release.sizeBytes),
                ].join('  ·  '),
                style: const TextStyle(color: Colors.white70)),
            if (release.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(release.notes, style: const TextStyle(height: 1.5)),
            ],
            if (busy) ...[
              const SizedBox(height: 18),
              LinearProgressIndicator(value: progress, color: _gold),
              const SizedBox(height: 8),
              Text(_opening
                  ? '正在打开安装程序…'
                  : progress == 1
                      ? '正在校验安装包…'
                      : progress == null
                          ? '正在下载  ${_formatBytes(_received)}'
                          : '${(progress * 100).floor()}%  ·  ${_formatBytes(_received)} / ${_formatBytes(_total)}'),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Color(0xFFFFAA92))),
            ] else if (_verified != null && !busy) ...[
              const SizedBox(height: 12),
              const Text('安装包已校验。如系统要求授权，允许安装后可直接重试。'),
            ],
          ],
        ),
        actions: [
          if (!release.force || busy)
            TextButton(
              onPressed: _opening
                  ? null
                  : () {
                      _cancel();
                      if (release.force) {
                        setState(() {});
                      } else {
                        Navigator.pop(context);
                      }
                    },
              child: Text(
                  busy
                      ? '取消下载'
                      : _verified != null
                          ? '关闭'
                          : '稍后',
                  style: const TextStyle(color: Colors.white70)),
            ),
          TextButton(
            onPressed: _opening ? null : _browser,
            child: Text(busy ? '改用浏览器下载' : '浏览器下载',
                style: const TextStyle(color: _gold)),
          ),
          if (!busy)
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: const Color(0xFF152016)),
              onPressed: _opening ? null : _install,
              child: Text(_verified != null
                  ? '重新安装'
                  : _error != null
                      ? '重试下载'
                      : '应用内更新'),
            ),
        ],
      ),
    );
  }
}
