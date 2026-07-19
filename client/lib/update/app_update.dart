import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../config.dart';

/// 检查服务器 version.json，提示下载并安装新 APK
class AppUpdate {
  AppUpdate._();

  static bool _checking = false;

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
      if (remoteCode <= localCode || apkUrl.isEmpty) return;
      if (!context.mounted) return;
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
          content: Text(
            notes.isEmpty ? '点击更新即可下载并安装，无需重新发安装包。' : notes,
            style: GoogleFonts.notoSansSc(color: Colors.white70, height: 1.4),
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
                await _downloadAndInstall(context, apkUrl, versionName);
              },
              child: Text('立即更新',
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
    String versionName,
  ) async {
    var progress = 0.0;
    StateSetter? setDlg;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          setDlg = setState;
          return AlertDialog(
            backgroundColor: const Color(0xFF1A2E24),
            title: Text('正在下载…',
                style: GoogleFonts.notoSansSc(color: const Color(0xFFC9A227))),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                  value: progress <= 0 ? null : progress,
                  color: const Color(0xFFC9A227),
                  backgroundColor: const Color(0x33FFFFFF),
                ),
                const SizedBox(height: 10),
                Text(
                  '${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%',
                  style: GoogleFonts.notoSansSc(color: Colors.white70),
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
      final total = res.contentLength;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/pok-$versionName.apk');
      final sink = file.openWrite();
      var received = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress = received / total;
          setDlg?.call(() {});
        }
      }
      await sink.close();
      client.close(force: true);
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      final result = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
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
