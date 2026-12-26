import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pok_client/main.dart';

class _NoSavedPreferences extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => null;

  // Keep font lookups pending to exercise the bundled fallback without HTTP.
  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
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
    expect(find.text('微信支付安全检测'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('赞助商广告'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('POK'), findsOneWidget);
    expect(find.textContaining('检查更新'), findsOneWidget);
  });
}
