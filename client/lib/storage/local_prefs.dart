import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 本地固化：昵称、最近房间号、头像等
class LocalPrefs {
  LocalPrefs._();
  static final LocalPrefs instance = LocalPrefs._();

  File? _file;
  Map<String, dynamic> _data = {};

  Future<void>? _loading;
  Future<void>? _writing;
  bool _dirty = false;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _file = File(p.join(dir.path, 'pok_prefs.json'));
      if (await _file!.exists()) {
        final raw = await _file!.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _data = decoded;
        } else if (decoded is Map) {
          _data = Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {
      _data = {};
    }
  }

  // 合并同一轮字段写入，避免两个写入同时截断偏好文件。
  Future<void> _save() {
    _dirty = true;
    return _writing ??= Future.microtask(_flush);
  }

  Future<void> _flush() async {
    try {
      _file ??= File(
        p.join(
          (await getApplicationDocumentsDirectory()).path,
          'pok_prefs.json',
        ),
      );
      while (_dirty) {
        _dirty = false;
        await _file!.writeAsString(jsonEncode(_data));
      }
    } catch (_) {
      // 目录不可写时仍保留当前会话的偏好。
    } finally {
      _writing = null;
    }
  }

  Future<Directory> _docsDir() async => getApplicationDocumentsDirectory();

  Future<File> _avatarFile() async {
    final dir = await _docsDir();
    return File(p.join(dir.path, 'pok_custom_avatar.jpg'));
  }

  String get nickname => (_data['nickname'] as String?)?.trim() ?? '';
  set nickname(String v) {
    if (nickname == v.trim()) return;
    _data['nickname'] = v.trim();
    _save();
  }

  String get lastRoomCode => (_data['lastRoomCode'] as String?)?.trim() ?? '';
  set lastRoomCode(String v) {
    if (lastRoomCode == v.trim().toUpperCase()) return;
    _data['lastRoomCode'] = v.trim().toUpperCase();
    _save();
  }

  int? get avatarId {
    final v = _data['avatarId'];
    if (v is int) return v;
    return null;
  }

  set avatarId(int? v) {
    if (avatarId == v) return;
    if (v == null) {
      _data.remove('avatarId');
    } else {
      _data['avatarId'] = v;
    }
    _save();
  }

  String get ttsVoiceName => (_data['ttsVoiceName'] as String?)?.trim() ?? '';
  set ttsVoiceName(String v) {
    _data['ttsVoiceName'] = v.trim();
    _save();
  }

  String get ttsVoiceLocale =>
      (_data['ttsVoiceLocale'] as String?)?.trim() ?? '';
  set ttsVoiceLocale(String v) {
    _data['ttsVoiceLocale'] = v.trim();
    _save();
  }

  String get ttsVoiceId => (_data['ttsVoiceId'] as String?)?.trim() ?? '';
  set ttsVoiceId(String v) {
    _data['ttsVoiceId'] = v.trim();
    _save();
  }

  String get ttsVoiceKey => (_data['ttsVoiceKey'] as String?)?.trim() ?? '';
  set ttsVoiceKey(String v) {
    _data['ttsVoiceKey'] = v.trim();
    _save();
  }

  bool get hasCustomAvatar => _data['hasCustomAvatar'] == true;

  bool get showProps => _data['showProps'] != false;
  bool get showStrength => _data['showStrength'] != false;
  bool get playVoiceChat => _data['playVoiceChat'] != false;
  bool get announceActions => _data['announceActions'] != false;
  bool get tableSounds => _data['tableSounds'] != false;

  void saveTableOptions({
    required bool showProps,
    required bool showStrength,
    required bool playVoiceChat,
    required bool announceActions,
    required bool tableSounds,
  }) {
    _data.addAll({
      'showProps': showProps,
      'showStrength': showStrength,
      'playVoiceChat': playVoiceChat,
      'announceActions': announceActions,
      'tableSounds': tableSounds,
    });
    _save();
  }

  String get avatarMime =>
      (_data['avatarMime'] as String?)?.trim().isNotEmpty == true
          ? (_data['avatarMime'] as String).trim()
          : 'image/jpeg';

  /// 保存自定义头像到本机，下次打开自动恢复并重新上传
  Future<void> saveCustomAvatar(
    List<int> bytes, {
    String mime = 'image/jpeg',
  }) async {
    try {
      final f = await _avatarFile();
      await f.writeAsBytes(bytes, flush: true);
      _data['hasCustomAvatar'] = true;
      _data['avatarMime'] = mime;
      await _save();
    } catch (_) {}
  }

  Future<void> clearCustomAvatar() async {
    _data['hasCustomAvatar'] = false;
    _data.remove('avatarMime');
    await _save();
    try {
      final f = await _avatarFile();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<String?> customAvatarLocalPath() async {
    if (!hasCustomAvatar) return null;
    try {
      final f = await _avatarFile();
      if (await f.exists()) return f.path;
    } catch (_) {}
    return null;
  }

  Future<String?> loadCustomAvatarBase64() async {
    if (!hasCustomAvatar) return null;
    try {
      final f = await _avatarFile();
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      if (bytes.isEmpty) return null;
      return base64Encode(bytes);
    } catch (_) {
      return null;
    }
  }
}
