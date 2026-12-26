import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import '../config.dart';

class UpdateRelease {
  const UpdateRelease({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    this.notes = '',
    this.force = false,
    this.sizeBytes = 0,
    this.sha256,
  });

  final int versionCode;
  final String versionName;
  final Uri apkUrl;
  final String notes;
  final bool force;
  final int sizeBytes;
  final String? sha256;
}

/// One check/download flow. Use a new instance after cancelling.
class UpdateService {
  UpdateService({Uri? baseUri, Duration? timeout})
      : _base = baseUri ?? Uri.parse('http://$kDefaultServerHost'),
        _timeout = timeout ?? const Duration(seconds: 15);

  final Uri _base;
  final Duration _timeout;
  HttpClient? _active;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _active?.close(force: true);
  }

  void _ensureActive() {
    if (_cancelled) throw const HttpException('下载已取消');
  }

  void _validateUrl(Uri url) {
    if ((url.scheme != 'http' && url.scheme != 'https') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.origin != _base.origin ||
        !url.path.toLowerCase().endsWith('.apk')) {
      throw const FormatException('安装包下载地址无效');
    }
  }

  Future<T> _get<T>(
    Uri url,
    Future<T> Function(HttpClientResponse response) consume,
  ) async {
    _ensureActive();
    if (_active != null) throw StateError('更新请求正在进行中');
    final client = HttpClient()..connectionTimeout = _timeout;
    _active = client;
    try {
      final request = await client.getUrl(url).timeout(_timeout);
      // Redirects must not bypass the same-origin check.
      request.followRedirects = false;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('更新请求失败（HTTP ${response.statusCode}）');
      }
      final result = await consume(response);
      _ensureActive();
      return result;
    } catch (_) {
      _ensureActive();
      rethrow;
    } finally {
      client.close(force: true);
      _active = null;
    }
  }

  Future<UpdateRelease?> check(int localCode) async {
    final uri = _base.resolve('/version.json').replace(
      queryParameters: {'t': '${DateTime.now().microsecondsSinceEpoch}'},
    );
    final body = await _get(uri, (response) async {
      final bytes = <int>[];
      await for (final chunk in response.timeout(_timeout)) {
        if (bytes.length + chunk.length > 65536) {
          throw const FormatException('版本信息过大');
        }
        bytes.addAll(chunk);
      }
      return utf8.decode(bytes);
    });
    _ensureActive();
    final data = jsonDecode(body);
    if (data is! Map<String, dynamic>) throw const FormatException('版本信息无效');
    final code = data['versionCode'];
    if (code is! int || code <= 0) throw const FormatException('版本号无效');
    if (code <= localCode) return null;
    final name = data['versionName'];
    final url = data['apkUrl'];
    final size = data['sizeBytes'] ?? 0;
    final hash = data['sha256'];
    if (name is! String ||
        name.trim().isEmpty ||
        url is! String ||
        size is! int ||
        size < 0) {
      throw const FormatException('版本信息不完整');
    }
    if (hash != null &&
        (hash is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hash))) {
      throw const FormatException('安装包校验信息无效');
    }
    final apk = _base.resolve(url);
    _validateUrl(apk);
    return UpdateRelease(
      versionCode: code,
      versionName: name.trim(),
      apkUrl:
          apk.replace(queryParameters: {...apk.queryParameters, 'v': '$code'}),
      notes: '${data['notes'] ?? ''}'.trim(),
      force: data['force'] == true,
      sizeBytes: size,
      sha256: (hash as String?)?.toLowerCase(),
    );
  }

  Future<File> download(
    UpdateRelease release,
    Directory directory,
    void Function(int received, int total) onProgress,
  ) async {
    _validateUrl(release.apkUrl);
    return _get(release.apkUrl, (response) async {
      // The server can return its HTML fallback with a 200 for missing files.
      if (response.headers.contentType?.mimeType == 'text/html') {
        throw const FormatException('服务器未提供安装包');
      }
      final length = response.contentLength;
      final total = release.sizeBytes > 0 ? release.sizeBytes : length;
      if (length >= 0 && length != total) {
        throw const FormatException('安装包大小与版本信息不符');
      }
      if (total <= 0 && release.sha256 == null) {
        throw const FormatException('缺少安装包大小和校验信息');
      }
      // Separate staging paths prevent a cancelled attempt deleting its retry.
      final staging = await directory.createTemp('pok-update-');
      try {
        final file = File(p.join(staging.path, 'download.part'));
        final sink = await file.open(mode: FileMode.write);
        var received = 0;
        final ticker = Stopwatch()..start();
        try {
          await for (final chunk in response.timeout(_timeout)) {
            _ensureActive();
            received += chunk.length;
            if (total > 0 && received > total) {
              throw const FormatException('安装包大小与版本信息不符');
            }
            await sink.writeFrom(chunk);
            _ensureActive();
            if (received == chunk.length || ticker.elapsedMilliseconds >= 100) {
              onProgress(received, total > 0 ? total : 0);
              ticker.reset();
            }
          }
        } finally {
          await sink.close();
        }
        _ensureActive();
        if (received < 4 || (total > 0 && received != total)) {
          throw const FormatException('安装包下载不完整');
        }
        onProgress(received, received);
        // Legacy manifests omit the hash. Always require the ZIP local header.
        final magic = await file.openRead(0, 4).expand((b) => b).toList();
        if (magic[0] != 0x50 ||
            magic[1] != 0x4b ||
            magic[2] != 3 ||
            magic[3] != 4) {
          throw const FormatException('安装包格式无效');
        }
        if (release.sha256 != null) {
          final digest = await crypto.sha256
              .bind(file.openRead().map((data) {
                _ensureActive();
                return data;
              }))
              .first;
          if (digest.toString() != release.sha256!.toLowerCase()) {
            throw const FormatException('安装包校验失败，请重新下载');
          }
        }
        _ensureActive();
        final dest = p.join(directory.path, 'pok-${release.versionCode}.apk');
        return await file.rename(dest);
      } finally {
        await staging.delete(recursive: true);
      }
    });
  }
}
