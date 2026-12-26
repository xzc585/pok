import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/main.dart';
import 'package:pok_client/screens/splash_ad_screen.dart';

class _NoSavedPreferences extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;
}

void main() {
  testWidgets('开屏播放完毕后进入大厅，可主动检查更新', (tester) async {
    final paths = PathProviderPlatform.instance;
    addTearDown(() => PathProviderPlatform.instance = paths);
    PathProviderPlatform.instance = _NoSavedPreferences();
    PackageInfo.setMockInitialValues(
      appName: 'POK',
      packageName: 'com.pok.game.pok_client',
      version: '1.4.11',
      buildNumber: '19',
      buildSignature: '',
    );
    await tester.pumpWidget(const PokApp());
    expect(find.byType(SplashAdScreen), findsOneWidget);
    expect(find.text('POK'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(SplashAdScreen), findsNothing);
    expect(find.text('POK'), findsOneWidget);
    expect(find.textContaining('检查更新'), findsOneWidget);
  });

  testWidgets('小屏五张红桃错峰翻面，三秒结束且不重复回调', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: SplashAdScreen(onFinished: () => calls++),
    ));
    expect(find.text('10'), findsNothing);
    await tester.pump(const Duration(milliseconds: 980));
    expect(find.text('10'), findsOneWidget);
    expect(find.text('J'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1140));
    final ranks = ['10', 'J', 'Q', 'K', 'A'];
    var left = 0.0;
    for (final rank in ranks) {
      final card = find.bySemanticsLabel('红桃$rank');
      expect(card, findsOneWidget);
      final rect = tester.getRect(card);
      expect(rect.left, greaterThan(left));
      expect(rect.right, lessThan(320));
      left = rect.right;
    }
    expect(find.text('皇家同花顺'), findsOneWidget);
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 900));
    expect(calls, 1);
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放中连点跳过只结束一次', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: SplashAdScreen(onFinished: () => calls++),
    ));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('跳过'));
    await tester.tap(find.text('跳过'));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 1);
  });

  testWidgets('减少动态效果时直接完成，不等待动画', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: SplashAdScreen(onFinished: () => calls++),
      ),
    ));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 1);
  });
}
