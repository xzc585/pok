import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';

/// 检查服务器 version.json，提示下载并安装新 APK
class AppUpdate {
  AppUpdate._();

  static bool _checking = false;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '未知大小';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static Future<int> _probeApkSize(String apkUrl) async {
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final req = await client.openUrl('HEAD', Uri.parse(apkUrl));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final len = res.contentLength;
      client.close(force: true);
      if (len > 0) return len;
    } catch (_) {}
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final req = await client.getUrl(Uri.parse(apkUrl));
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final cr = res.headers.value(HttpHeaders.contentRangeHeader);
      client.close(force: true);
      // bytes 0-0/123456
      final m = RegExp(r'/(\d+)$').firstMatch(cr ?? '');
      if (m != null) return int.tryParse(m.group(1)!) ?? 0;
    } catch (_) {}
    return 0;
  }

  static Future<void> check(BuildContext context, {bool silent = true}) async {
    if (!Platform.isAndroid || _checking) return;
    _checking = true;
    try {
      final info = await PackageInfo.fromPlatform();
      final localCode = int.tryParse(info.buildNumber) ?? 0;
      final host = kDefaultServerHost.replaceAll(RegExp(r'^https?://'), '');
      final uri = Uri.parse('http://$host/version.json');
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        client.close(force: true);
        return;
      }
      final body = await res.transform(utf8.decoder).join();
      client.close(force: true);
      final json = jsonDecode(body) as Map<String, dynamic>;
      final remoteCode = (json['versionCode'] as num?)?.toInt() ?? 0;
      final versionName = '${json['versionName'] ?? ''}';
      final apkUrl = '${json['apkUrl'] ?? ''}';
      final notes = '${json['notes'] ?? ''}';
      final force = json['force'] == true;
      var sizeBytes = (json['sizeBytes'] as num?)?.toInt() ?? 0;
      if (remoteCode <= localCode || apkUrl.isEmpty) return;
      if (sizeBytes <= 0) sizeBytes = await _probeApkSize(apkUrl);
      if (!context.mounted) return;

      final sizeText = formatBytes(sizeBytes);
      await showDialog<void>(
        context: context,
        barrierDismissible: !force,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1A2E24),
          title: Text(
            '发现新版本 $versionName',
            style: GoogleFonts.notoSansSc(
              color: const Color(0xFFC9A227),
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                notes.isEmpty ? '有新版本可更新。' : notes,
                style: GoogleFonts.notoSansSc(color: Colors.white70, height: 1.4),
              ),
              const SizedBox(height: 10),
              Text(
                '安装包大小：$sizeText',
                style: GoogleFonts.notoSansSc(
                  color: const Color(0xFFE8D5A3),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          actions: [
            if (!force)
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('稍后',
                    style: GoogleFonts.notoSansSc(color: Colors.white54)),
              ),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final uri = Uri.parse(apkUrl);
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } else if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('无法打开浏览器，请手动访问：$apkUrl')),
                  );
                }
              },
              child: Text('浏览器下载',
                  style: GoogleFonts.notoSansSc(color: Colors.white70)),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await _downloadAndInstall(
                  context,
                  apkUrl,
                  versionName,
                  expectedBytes: sizeBytes,
                );
              },
              child: Text('应用内更新',
                  style: GoogleFonts.notoSansSc(
                      color: const Color(0xFFC9A227),
                      fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    } catch (e) {
      debugPrint('update check: $e');
      if (!silent && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('检查更新失败: $e')),
        );
      }
    } finally {
      _checking = false;
    }
  }

  static Future<void> _downloadAndInstall(
    BuildContext context,
    String apkUrl,
    String versionName, {
    int expectedBytes = 0,
  }) async {
    var progress = 0.0;
    var received = 0;
    var total = expectedBytes;
    StateSetter? setDlg;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          setDlg = setState;
          final pct = (progress * 100).clamp(0, 100).toStringAsFixed(0);
          final recvText = formatBytes(received);
          final totalText = total > 0 ? formatBytes(total) : '计算中';
          return AlertDialog(
            backgroundColor: const Color(0xFF1A2E24),
            title: Text('正在下载…',
                style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227))),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: progress <= 0 ? null : progress.clamp(0.0, 1.0),
                  color: const Color(0xFFC9A227),
                  backgroundColor: const Color(0x33FFFFFF),
                ),
                const SizedBox(height: 10),
                Text(
                  '$pct%  ·  $recvText / $totalText',
                  style: GoogleFonts.notoSansSc(color: Colors.white70),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final uri = Uri.parse(apkUrl);
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                  child: Text('改用浏览器下载',
                      style: GoogleFonts.notoSansSc(
                          color: const Color(0xFFC9A227), fontSize: 13)),
                ),
              ],
            ),
          );
        },
      ),
    );

    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final req = await client.getUrl(Uri.parse(apkUrl));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw Exception('下载失败 HTTP ${res.statusCode}');
      }
      if (res.contentLength > 0) total = res.contentLength;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/pok-$versionName.apk');
      final sink = file.openWrite();
      received = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress = received / total;
        }
        setDlg?.call(() {});
      }
      await sink.close();
      client.close(force: true);
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      final result = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('请允许安装未知应用后重试：${result.message}')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新失败: $e')),
        );
      }
    }
  }
}
