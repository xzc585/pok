import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/update/app_update.dart';
import 'package:pok_client/update/update_service.dart';

class _Paths extends PathProviderPlatform {
  @override
  Future<String> getTemporaryPath() async => Directory.systemTemp.path;
}

class _StubUpdate extends UpdateService {
  bool cancelled = false;
  bool force = false;
  bool current = false;
  bool fail = false;
  int checks = 0;
  late final downloadResult = Completer<File>();

  @override
  Future<UpdateRelease?> check(int localCode) async {
    expect(localCode, 18);
    checks++;
    if (fail) throw const HttpException('offline');
    if (current) return null;
    return UpdateRelease(
      versionCode: 19,
      versionName: '1.4.11',
      force: force,
      sizeBytes: 1024,
      notes: '优化重连',
      apkUrl: Uri.parse('http://localhost/app/pok-release.apk?v=19'),
    );
  }

  @override
  Future<File> download(UpdateRelease release, Directory directory,
      void Function(int, int) onProgress) {
    onProgress(512, 1024);
    return downloadResult.future;
  }

  @override
  void cancel() => cancelled = true;
}

void main() {
  late _StubUpdate service;
  late int verifications;
  late int browserLaunches;
  setUp(() {
    service = _StubUpdate();
    verifications = 0;
    browserLaunches = 0;
    PackageInfo.setMockInitialValues(
      appName: 'POK',
      packageName: 'com.pok.game.pok_client',
      version: '1.4.10',
      buildNumber: '18',
      buildSignature: '',
    );
    final old = PathProviderPlatform.instance;
    addTearDown(() => PathProviderPlatform.instance = old);
    PathProviderPlatform.instance = _Paths();
  });

  Future<void> show(WidgetTester tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('pok/update'),
      (call) async {
        verifications++;
        return false;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        browserLaunches++;
        return true;
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: AppUpdateButton(
        enabled: true,
        createService: () => service,
      )),
    ));
    await tester.pumpAndSettle();
    // Manual checks bypass the automatic check cooldown after returning to the lobby.
    if (service.checks == 0) {
      await tester.tap(find.textContaining('检查更新'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('没有新版时自动检查静默，手动检查有结果，失败可重试', (tester) async {
    service.current = true;
    await show(tester);
    expect(find.textContaining('已是最新'), findsNothing);
    expect(find.textContaining('v1.4.10'), findsOneWidget);
    await tester.tap(find.textContaining('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('已是最新版本 v1.4.10'), findsOneWidget);
    service.fail = true;
    await tester.tap(find.textContaining('检查更新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('检查更新失败'), findsOneWidget);
    service.fail = service.current = false;
    await tester.tap(find.text('v1.4.10  ·  检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v1.4.11'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('v1.4.10  ·  检查更新'), findsOneWidget);
  });

  for (final method in ['取消下载', '返回', '改用浏览器下载']) {
    testWidgets('$method 会终止下载，迟到结果不会触发安装或关闭大厅', (tester) async {
      await show(tester);
      expect(find.text('优化重连'), findsOneWidget);
      await tester.tap(find.text('应用内更新'));
      await tester.pumpAndSettle();
      expect(find.textContaining('50%'), findsOneWidget);
      if (method == '返回') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text(method));
      }
      await tester.pumpAndSettle();
      expect(service.cancelled, isTrue);
      expect(browserLaunches, method == '改用浏览器下载' ? 1 : 0);
      service.downloadResult.complete(File('ignored.apk'));
      await tester.pumpAndSettle();
      expect(verifications, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('检查更新'), findsOneWidget);
    });
  }

  testWidgets('下载校验失败留在更新弹窗并提供重试', (tester) async {
    await show(tester);
    await tester.tap(find.text('应用内更新'));
    await tester.pumpAndSettle();
    service.downloadResult.completeError(const FormatException('安装包校验失败'));
    await tester.pumpAndSettle();
    expect(find.text('安装包校验失败'), findsOneWidget);
    expect(find.text('重试下载'), findsOneWidget);
    expect(verifications, 0);
  });

  testWidgets('强制更新时系统返回不能绕过提示，取消下载可以重试', (tester) async {
    service.force = true;
    await show(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('稍后'), findsNothing);
    await tester.tap(find.text('应用内更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消下载'));
    await tester.pumpAndSettle();
    expect(service.cancelled, isTrue);
    expect(find.text('应用内更新'), findsOneWidget);
  });
}
