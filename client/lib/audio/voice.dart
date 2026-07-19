import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../storage/local_prefs.dart';
import 'offline_tts.dart';

class ChatVoiceMeta {
  final String? key;
  final String? name;
  final String? locale;
  final String? id;
  final String? gender; // female | male | unknown

  const ChatVoiceMeta({
    this.key,
    this.name,
    this.locale,
    this.id,
    this.gender,
  });

  Map<String, dynamic> toJson() => {
        if (key != null) 'key': key,
        if (name != null) 'name': name,
        if (locale != null) 'locale': locale,
        if (id != null) 'id': id,
        if (gender != null) 'gender': gender,
      };

  factory ChatVoiceMeta.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ChatVoiceMeta();
    return ChatVoiceMeta(
      key: json['key'] as String?,
      name: json['name'] as String?,
      locale: json['locale'] as String?,
      id: json['id'] as String?,
      gender: json['gender'] as String?,
    );
  }
}

/// 优先内置离线声线；系统 TTS 仅作兜底
class Voice {
  Voice._();
  static final Voice instance = Voice._();

  final FlutterTts _tts = FlutterTts();
  bool enabled = true;
  bool _ready = false;
  String? _last;

  String currentLabel = '甜甜女声（内置）';
  List<Map<String, String>> voices = [];
  ChatVoiceMeta? _profile;
  bool _useBuiltin = true;

  Future<void> init() async {
    try {
      await OfflineVoiceEngine.instance.init();
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.92);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.05);
      await refreshVoices();
      await _applySavedVoice();
      _ready = true;
    } catch (e) {
      debugPrint('tts init: $e');
      _ready = OfflineVoiceEngine.instance.ready;
    }
  }

  Future<void> refreshVoices() async {
    if (!OfflineVoiceEngine.instance.ready) {
      await OfflineVoiceEngine.instance.init();
    }
    voices = List<Map<String, String>>.from(OfflineVoiceEngine.instance.voices);
    if (voices.isEmpty) {
      // 极端兜底：仍给两个档位（走系统 TTS）
      voices = [
        {
          'key': 'sys_f',
          'label': '系统女声',
          'name': '系统女声',
          'locale': 'zh-CN',
          'gender': 'female',
        },
        {
          'key': 'sys_m',
          'label': '系统男声',
          'name': '系统男声',
          'locale': 'zh-CN',
          'gender': 'male',
        },
      ];
      _useBuiltin = false;
    } else {
      _useBuiltin = true;
    }
  }

  Future<void> _applySavedVoice() async {
    await LocalPrefs.instance.load();
    final savedKey = LocalPrefs.instance.ttsVoiceKey;
    Map<String, String>? pick;
    for (final v in voices) {
      if (savedKey.isNotEmpty && v['key'] == savedKey) {
        pick = v;
        break;
      }
    }
    pick ??= voices.firstWhere(
      (v) => v['key'] == OfflineVoiceEngine.femaleKey,
      orElse: () => voices.first,
    );
    await setVoice(pick);
  }

  Future<void> setVoice(Map<String, String> voice, {bool persist = true}) async {
    currentLabel = voice['label'] ?? voice['name'] ?? '内置声线';
    _profile = ChatVoiceMeta(
      key: voice['key'],
      name: voice['name'],
      locale: voice['locale'] ?? 'zh-CN',
      id: voice['identifier'] ?? voice['key'],
      gender: voice['gender'],
    );
    if (persist) {
      LocalPrefs.instance.ttsVoiceName = voice['name'] ?? '';
      LocalPrefs.instance.ttsVoiceLocale = voice['locale'] ?? 'zh-CN';
      LocalPrefs.instance.ttsVoiceId = voice['identifier'] ?? voice['key'] ?? '';
      LocalPrefs.instance.ttsVoiceKey = voice['key'] ?? '';
    }
  }

  ChatVoiceMeta? getChatVoice() => _profile;

  Future<void> cycleNext() async {
    if (voices.isEmpty) await refreshVoices();
    if (voices.isEmpty) return;
    final cur = LocalPrefs.instance.ttsVoiceKey;
    final idx = voices.indexWhere((v) => v['key'] == cur);
    final next = voices[(idx + 1) % voices.length];
    await setVoice(next);
    await preview();
  }

  Future<Map<String, String>?> _resolveVoice(ChatVoiceMeta? meta) async {
    if (voices.isEmpty) await refreshVoices();
    if (meta == null) return null;
    for (final v in voices) {
      if (meta.key != null && v['key'] == meta.key) return v;
    }
    if (meta.gender == 'female' || meta.gender == 'male') {
      for (final v in voices) {
        if (v['gender'] == meta.gender) return v;
      }
    }
    return null;
  }

  Future<void> speakAs(String text, ChatVoiceMeta? meta) async {
    if (!enabled || text.isEmpty) return;
    if (!_ready) await init();
    final resolved = await _resolveVoice(meta);
    final key = resolved?['key'] ?? meta?.key ?? _profile?.key;
    final gender = resolved?['gender'] ?? meta?.gender ?? _profile?.gender;
    await _speakInternal(text, key: key, gender: gender, force: true);
  }

  Future<void> preview() => speak('轮到你了。跟注。加注。', force: true);

  Future<void> speak(String text, {bool force = false}) async {
    if (!enabled || text.isEmpty) return;
    if (!_ready) await init();
    await _speakInternal(
      text,
      key: _profile?.key,
      gender: _profile?.gender,
      force: force,
    );
  }

  Future<void> _speakInternal(
    String text, {
    String? key,
    String? gender,
    bool force = false,
  }) async {
    if (!force && _last == text) return;
    _last = text;
    if (_useBuiltin && OfflineVoiceEngine.instance.ready) {
      try {
        await OfflineVoiceEngine.instance.speak(
          text,
          key: key,
          gender: gender,
        );
        return;
      } catch (e) {
        debugPrint('builtin speak fallback: $e');
      }
    }
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('tts: $e');
    }
  }

  Future<void> action(String? a, {String? name}) async {
    final who = (name == null || name.isEmpty) ? '' : '$name';
    switch (a) {
      case 'fold':
        return speak(who.isEmpty ? '弃牌' : '$who，弃牌');
      case 'check':
        return speak(who.isEmpty ? '过牌' : '$who，过牌');
      case 'call':
        return speak(who.isEmpty ? '跟注' : '$who，跟注');
      case 'raise':
        return speak(who.isEmpty ? '加注' : '$who，加注');
      case 'all_in':
        return speakAllIn(who);
      default:
        return;
    }
  }

  Future<void> speakAllIn(String who) async {
    final text = who.isEmpty ? 'ALL IN！' : '$who，ALL IN！';
    return speak(text, force: true);
  }

  Future<void> yourTurn() => speak('轮到你了', force: true);
  Future<void> pleaseReady() => speak('请准备', force: true);
  Future<void> win(String name) => speak('$name，获胜', force: true);
  Future<void> prop(String from, String propLabel) =>
      speak('$from 丢出$propLabel', force: true);
  Future<void> startGame() => speak('游戏开始', force: true);
}
