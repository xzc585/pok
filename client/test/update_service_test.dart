import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pok_client/update/update_service.dart';

void main() {
  late HttpServer server;
  late Directory directory;
  late Uri base;
  late UpdateService service;
  late Map<String, dynamic> manifest;
  late Future<void> Function(HttpResponse response) sendPackage;
  final apk = [0x50, 0x4b, 3, 4, ...List.generate(128, (i) => i)];
  final requests = <Uri>[];

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    directory = await Directory.systemTemp.createTemp('pok-test-');
    base = Uri.parse('http://127.0.0.1:${server.port}');
    service = UpdateService(baseUri: base);
    manifest = {
      'versionCode': 19,
      'versionName': '1.4.11',
      'apkUrl': '$base/app/pok-release.apk',
      'sizeBytes': apk.length,
      'sha256': sha256.convert(apk).toString().toUpperCase(),
      'force': true,
      'notes': '更新说明',
    };
    sendPackage = (res) async => res.add(apk);
    server.listen((request) async {
      requests.add(request.uri);
      final response = request.response;
      if (request.uri.path == '/version.json') {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(manifest));
      } else {
        await sendPackage(response);
      }
      await response.close();
    });
  });

  tearDown(() async {
    service.cancel();
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<File> download() async {
    final release = (await service.check(18))!;
    return service.download(release, directory, (_, __) {});
  }

  test('build number determines whether an update is needed', () async {
    expect(await service.check(19), isNull);
    expect(await service.check(20), isNull);
    final result = (await service.check(18))!;
    expect(result.versionCode, 19);
    expect(result.versionName, '1.4.11');
    expect(result.notes, '更新说明');
    expect(result.force, isTrue);
    expect(result.sizeBytes, apk.length);
    expect(result.sha256, sha256.convert(apk).toString());
    expect(result.apkUrl.queryParameters['v'], '19');
    expect(requests.last.queryParameters['t'], isNotEmpty);
  });

  test('a complete verified package is renamed and reports progress', () async {
    final release = (await service.check(18))!;
    var finalCount = 0;
    final file = await service.download(release, directory, (received, total) {
      expect(total, apk.length);
      finalCount = received;
    });
    expect(finalCount, apk.length);
    expect(file.path, endsWith('.apk'));
    expect(await file.readAsBytes(), apk);
    expect(directory.listSync(), hasLength(1));
  });

  test('supports old manifests with a known size and no checksum', () async {
    manifest.remove('sha256');
    manifest['apkUrl'] = '/app/pok-release.apk';
    expect(await (await download()).readAsBytes(), apk);
  });

  test('rejects unsafe origins and invalid checksum metadata', () async {
    for (final url in [
      '//example.com/pok.apk',
      'https://127.0.0.1:${server.port}/pok.apk',
      'file:///tmp/pok.apk',
      '$base/index.html',
    ]) {
      manifest['apkUrl'] = url;
      await expectLater(service.check(18), throwsFormatException);
    }
    manifest['apkUrl'] = '/app/pok.apk';
    manifest['sha256'] = 'malformed';
    await expectLater(service.check(18), throwsFormatException);
  });

  test('does not follow HTTP redirects', () async {
    sendPackage = (res) async {
      res.statusCode = HttpStatus.found;
      res.headers.set(HttpHeaders.locationHeader, '/redirected.apk');
    };
    await expectLater(download(), throwsA(isA<HttpException>()));
    expect(requests, hasLength(2));
    expect(directory.listSync(), isEmpty);
  });

  test('rejects HTML, corrupted and incomplete downloads without residue',
      () async {
    sendPackage = (res) async {
      res.headers.contentType = ContentType.html;
      res.write('<html>not an APK</html>');
    };
    await expectLater(download(), throwsFormatException);
    for (final body in [
      [...apk]..last = 255,
      apk.sublist(0, 12),
      [...apk, 1],
    ]) {
      sendPackage = (res) async => res.add(body);
      await expectLater(download(), throwsFormatException);
      expect(directory.listSync(), isEmpty);
    }
    manifest.remove('sha256');
    sendPackage = (res) async => res.add(List.filled(apk.length, 0));
    await expectLater(download(), throwsFormatException);
    expect(directory.listSync(), isEmpty);
  });

  test('a stalled stream times out and cleans staging files', () async {
    service = UpdateService(
        baseUri: base, timeout: const Duration(milliseconds: 300));
    final unblock = Completer<void>();
    sendPackage = (res) async {
      res.bufferOutput = false;
      res.add(apk.sublist(0, 8));
      await res.flush();
      await unblock.future;
    };
    try {
      await expectLater(download(), throwsA(isA<TimeoutException>()));
      expect(directory.listSync(), isEmpty);
    } finally {
      unblock.complete();
    }
  });

  test('cancel stops an in-flight download, then a new attempt can succeed',
      () async {
    final unblock = Completer<void>();
    sendPackage = (res) async {
      res.bufferOutput = false;
      res.add(apk.sublist(0, 8));
      await res.flush();
      await unblock.future;
    };
    final release = (await service.check(18))!;
    try {
      final task = service.download(release, directory, (_, __) {
        Timer(const Duration(milliseconds: 30), service.cancel);
      });
      await expectLater(task.timeout(const Duration(seconds: 2)),
          throwsA(isA<HttpException>()));
      expect(directory.listSync(), isEmpty);
    } finally {
      unblock.complete();
    }
    service = UpdateService(baseUri: base);
    sendPackage = (res) async => res.add(apk);
    expect(await (await download()).readAsBytes(), apk);
  });
}
