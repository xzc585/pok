import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../storage/local_prefs.dart';
import 'offline_tts.dart';
import 'voice_room.dart';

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

/// 内置小雅 + 手机系统声线；记住用户上次选择
class Voice {
  Voice._();
  static final Voice instance = Voice._();

  final FlutterTts _tts = FlutterTts();
  bool enabled = true;
  bool _ready = false;
  String? _last;

  final label = ValueNotifier<String>('系统声线');
  List<Map<String, String>> voices = [];
  ChatVoiceMeta? _profile;

  static final _known = <RegExp, List<String>>{
    RegExp(r'ting-?ting|婷婷', caseSensitive: false): ['婷婷（女声）', 'female'],
    RegExp(r'mei-?jia|美嘉', caseSensitive: false): ['美嘉（女声）', 'female'],
    RegExp(r'sin-?ji|善怡', caseSensitive: false): ['善怡（女声）', 'female'],
    RegExp(r'tian-?tian|甜甜', caseSensitive: false): ['甜甜（女声）', 'female'],
    RegExp(r'xiao.?xiao|晓晓', caseSensitive: false): ['晓晓（女声）', 'female'],
    RegExp(r'xiao.?yi|晓伊', caseSensitive: false): ['晓伊（女声）', 'female'],
    RegExp(r'yunxi|云希', caseSensitive: false): ['云希（男声）', 'male'],
    RegExp(r'yunyang|云扬', caseSensitive: false): ['云扬（男声）', 'male'],
    RegExp(r'yunjian|云健', caseSensitive: false): ['云健（男声）', 'male'],
    RegExp(r'kangkang|康康', caseSensitive: false): ['康康（男声）', 'male'],
  };

  Future<void>? _initializing;

  Future<void> init() {
    if (_ready) return Future.value();
    return _initializing ??= _initialize().whenComplete(() => _initializing = null);
  }

  Future<void> _initialize() async {
    try {
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.92);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.05);
      try {
        await _tts.awaitSpeakCompletion(true);
      } catch (_) {}
      // 先刷系统声线；内置小雅仅在无系统声线时加载，或作为列表备用项
      await refreshVoices();
      await _applySavedVoice();
      _ready = true;
    } catch (e) {
      debugPrint('tts init: $e');
      _ready = voices.isNotEmpty || OfflineVoiceEngine.instance.ready;
    }
  }

  String _detectGender(String name, String id) {
    final s = '$name $id';
    for (final e in _known.entries) {
      if (e.key.hasMatch(s)) return e.value[1];
    }
    if (RegExp(r'female|woman|女', caseSensitive: false).hasMatch(s)) {
      return 'female';
    }
    if (RegExp(r'male|man|男', caseSensitive: false).hasMatch(s)) {
      return 'male';
    }
    return 'unknown';
  }

  String _zhLabel(String name, String id, String gender, int bucket) {
    final s = '$name $id';
    for (final e in _known.entries) {
      if (e.key.hasMatch(s)) return e.value[0];
    }
    if (gender == 'female') return '女声$bucket';
    if (gender == 'male') return '男声$bucket';
    return '中文声线$bucket';
  }

  List<Map<String, String>> get _systemVoices =>
      voices.where((v) => v['builtin'] != '1').toList();

  Map<String, String>? _pickDefaultSystem() {
    final sys = _systemVoices;
    if (sys.isEmpty) return null;
    for (final v in sys) {
      if (v['gender'] == 'female') return v;
    }
    return sys.first;
  }

  Future<void> refreshVoices() async {
    final system = <Map<String, String>>[];
    try {
      final raw = await _tts.getVoices;
      final list = <Map<String, String>>[];
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map) continue;
          final m = Map<String, dynamic>.from(item);
          final name = '${m['name'] ?? ''}';
          final locale = '${m['locale'] ?? ''}';
          final id = '${m['identifier'] ?? ''}';
          if (name.isEmpty && id.isEmpty) continue;
          list.add({
            'name': name,
            'locale': locale.isEmpty ? 'zh-CN' : locale,
            if (id.isNotEmpty) 'identifier': id,
          });
        }
      }
      final zh = list
          .where((v) => RegExp(
                r'zh|cmn|yue|chinese|中国|香港|台湾|粤|晓|云|婷|美嘉',
                caseSensitive: false,
              ).hasMatch('${v['locale']} ${v['name']}'))
          .toList();
      final src = zh.isNotEmpty ? zh : list;
      src.sort((a, b) {
        final as = (a['locale'] ?? '').toLowerCase().contains('zh-cn') ? 0 : 1;
        final bs = (b['locale'] ?? '').toLowerCase().contains('zh-cn') ? 0 : 1;
        if (as != bs) return as - bs;
        return (a['name'] ?? '').compareTo(b['name'] ?? '');
      });
      var f = 0, m = 0, u = 0;
      for (final v in src) {
        final gender = _detectGender(v['name'] ?? '', v['identifier'] ?? '');
        late int bucket;
        late String key;
        if (gender == 'female') {
          bucket = ++f;
          key = 'sys_f_${f - 1}';
        } else if (gender == 'male') {
          bucket = ++m;
          key = 'sys_m_${m - 1}';
        } else {
          bucket = ++u;
          key = 'sys_u_${u - 1}';
        }
        system.add({
          ...v,
          'gender': gender,
          'key': key,
          'label': _zhLabel(
              v['name'] ?? '', v['identifier'] ?? '', gender, bucket),
          'builtin': '0',
        });
      }
    } catch (e) {
      debugPrint('system voices: $e');
    }

    // 无系统声线才立即加载内置；有系统时只挂列表末尾作备用（点选再 init）
    if (system.isEmpty) {
      await OfflineVoiceEngine.instance.init();
    }
    final builtin = OfflineVoiceEngine.instance.voices;
    voices = [...system, ...builtin];
  }

  Future<void> _applySavedVoice() async {
    await LocalPrefs.instance.load();
    final savedKey = LocalPrefs.instance.ttsVoiceKey;
    final savedId = LocalPrefs.instance.ttsVoiceId;
    final savedName = LocalPrefs.instance.ttsVoiceName;
    final sys = _systemVoices;

    Map<String, String>? pick;

    // 默认优先手机系统声线；曾选内置且现已有系统声线 → 自动切到系统
    final savedIsBuiltin = OfflineVoiceEngine.instance.isBuiltinKey(savedKey) ||
        savedKey.startsWith('builtin_') ||
        savedName.contains('小雅');

    if (sys.isNotEmpty && (savedKey.isEmpty || savedIsBuiltin)) {
      pick = _pickDefaultSystem();
      await setVoice(pick!, persist: true);
      return;
    }

    for (final v in voices) {
      if (savedKey.isNotEmpty && v['key'] == savedKey) {
        pick = v;
        break;
      }
    }
    if (pick == null && savedId.isNotEmpty) {
      for (final v in voices) {
        if (v['identifier'] == savedId) {
          pick = v;
          break;
        }
      }
    }
    if (pick == null && savedName.isNotEmpty) {
      for (final v in voices) {
        if (v['name'] == savedName || v['label'] == savedName) {
          pick = v;
          break;
        }
      }
    }
    if (pick == null &&
        (savedKey == 'builtin_sweet_m' || savedKey.contains('chaowen'))) {
      for (final v in sys) {
        if (v['gender'] == 'male') {
          pick = v;
          break;
        }
      }
    }
    // 仍无系统 → 内置备用
    pick ??= _pickDefaultSystem();
    if (pick == null) {
      await OfflineVoiceEngine.instance.init();
      await refreshVoices();
      for (final v in voices) {
        if (v['key'] == OfflineVoiceEngine.femaleKey) {
          pick = v;
          break;
        }
      }
      pick ??= voices.isNotEmpty ? voices.first : null;
    }
    if (pick == null) return;
    final hadSaved = savedKey.isNotEmpty ||
        savedId.isNotEmpty ||
        savedName.isNotEmpty;
    await setVoice(pick, persist: !hadSaved || savedIsBuiltin);
  }

  bool _isBuiltin(Map<String, String>? v) =>
      v != null &&
      (v['builtin'] == '1' ||
          OfflineVoiceEngine.instance.isBuiltinKey(v['key']));

  Future<void> setVoice(Map<String, String> voice, {bool persist = true}) async {
    label.value = voice['label'] ?? voice['name'] ?? '声线';
    _profile = ChatVoiceMeta(
      key: voice['key'],
      name: voice['name'],
      locale: voice['locale'] ?? 'zh-CN',
      id: voice['identifier'] ?? voice['key'],
      gender: voice['gender'],
    );
    if (_isBuiltin(voice)) {
      // 用户手动选备用内置时再加载模型
      if (!OfflineVoiceEngine.instance.ready) {
        await OfflineVoiceEngine.instance.init();
      }
    } else {
      try {
        final payload = <String, String>{
          'name': voice['name'] ?? '',
          'locale': voice['locale'] ?? 'zh-CN',
        };
        if ((voice['identifier'] ?? '').isNotEmpty) {
          await _tts.setVoice({'identifier': voice['identifier']!});
        } else {
          await _tts.setVoice(payload);
        }
        await _tts.setLanguage(payload['locale']!);
      } catch (e) {
        debugPrint('set system voice: $e');
      }
    }
    if (persist) {
      LocalPrefs.instance.ttsVoiceName = voice['name'] ?? '';
      LocalPrefs.instance.ttsVoiceLocale = voice['locale'] ?? 'zh-CN';
      LocalPrefs.instance.ttsVoiceId = voice['identifier'] ?? voice['key'] ?? '';
      LocalPrefs.instance.ttsVoiceKey = voice['key'] ?? '';
    }
  }

  ChatVoiceMeta? getChatVoice() => _profile;

  Future<void> cycleNext() async {
    await init();
    if (voices.isEmpty) await refreshVoices();
    if (voices.isEmpty) return;
    final cur = LocalPrefs.instance.ttsVoiceKey;
    final idx = voices.indexWhere((v) => v['key'] == cur);
    final next = voices[(idx < 0 ? 0 : idx + 1) % voices.length];
    await setVoice(next);
    await preview();
  }

  Future<Map<String, String>?> _resolveVoice(ChatVoiceMeta? meta) async {
    if (voices.isEmpty) await refreshVoices();
    if (meta == null) return null;
    for (final v in voices) {
      if (meta.key != null && v['key'] == meta.key) return v;
    }
    for (final v in voices) {
      if (meta.id != null &&
          meta.id!.isNotEmpty &&
          v['identifier'] == meta.id) {
        return v;
      }
    }
    for (final v in voices) {
      if (meta.name != null &&
          (v['name'] == meta.name || v['label'] == meta.name)) {
        return v;
      }
    }
    if (meta.gender == 'female' || meta.gender == 'male') {
      for (final v in voices) {
        if (v['gender'] == meta.gender) return v;
      }
    }
    return null;
  }

  Future<void> _applySystemVoice(Map<String, String> voice) async {
    final payload = <String, String>{
      'name': voice['name'] ?? '',
      'locale': voice['locale'] ?? 'zh-CN',
    };
    if ((voice['identifier'] ?? '').isNotEmpty) {
      await _tts.setVoice({'identifier': voice['identifier']!});
    } else {
      await _tts.setVoice(payload);
    }
    await _tts.setLanguage(payload['locale']!);
  }

  Future<void> speakAs(String text, ChatVoiceMeta? meta) async {
    if (!enabled || text.isEmpty) return;
    if (!_ready) await init();
    final resolved = await _resolveVoice(meta);
    final key = resolved?['key'] ?? meta?.key;
    await _speakInternal(
      text,
      key: key,
      voice: resolved,
      force: true,
    );
  }

  Future<void> preview() => speak('轮到你了。跟注。加注。', force: true);

  Future<void> speak(String text, {bool force = false}) async {
    if (!enabled || text.isEmpty) return;
    if (!_ready) await init();
    Map<String, String>? mine;
    if (_profile?.key != null) {
      for (final v in voices) {
        if (v['key'] == _profile!.key) {
          mine = v;
          break;
        }
      }
    }
    await _speakInternal(
      text,
      key: _profile?.key,
      voice: mine,
      force: force,
    );
  }

  Future<void> _speakInternal(
    String text, {
    String? key,
    Map<String, String>? voice,
    bool force = false,
  }) async {
    if (!force && _last == text) return;
    _last = text;

    final useBuiltin = OfflineVoiceEngine.instance.isBuiltinKey(key) ||
        (voice != null && _isBuiltin(voice));
    // 内置 TTS 在 OfflineVoiceEngine 内自己 hold 开麦
    if (useBuiltin) {
      if (!OfflineVoiceEngine.instance.ready) {
        await OfflineVoiceEngine.instance.init();
      }
      if (OfflineVoiceEngine.instance.ready) {
        final ok = await OfflineVoiceEngine.instance.speak(text);
        if (ok) return;
      }
    }

    // 系统 TTS：与开麦同时时压低口播
    VoiceRoom.instance.beginTtsHold();
    try {
      await _tts.stop();
      if (voice != null && !_isBuiltin(voice)) {
        await _applySystemVoice(voice);
      } else if (_profile != null &&
          !OfflineVoiceEngine.instance.isBuiltinKey(_profile!.key)) {
        final mine = await _resolveVoice(_profile);
        if (mine != null) await _applySystemVoice(mine);
      }
      final micBusy = VoiceRoom.instance.micOn ||
          VoiceRoom.instance.hasIncoming ||
          VoiceRoom.instance.isMixing;
      await _tts.setVolume(micBusy ? 0.38 : 1.0);
      await _tts.speak(text);
    } catch (e) {
      debugPrint('tts: $e');
    } finally {
      try {
        await _tts.setVolume(1.0);
      } catch (_) {}
      VoiceRoom.instance.endTtsHold();
    }
  }

  Future<void> action(String? a, {String? name}) async {
    // 常规行动不播昵称（过长）；互动道具才带名字
    switch (a) {
      case 'fold':
        return speak('弃牌');
      case 'check':
        return speak('过牌');
      case 'call':
        return speak('跟注');
      case 'raise':
        return speak('加注');
      case 'all_in':
        return speakAllIn();
      default:
        return;
    }
  }

  Future<void> speakAllIn([String who = '']) async {
    return speak('ALL IN！', force: true);
  }

  Future<void> yourTurn() => speak('轮到你了', force: true);
  Future<void> pleaseReady() => speak('请准备', force: true);
  Future<void> win([String name = '']) => speak('获胜', force: true);
  Future<void> prop(String from, String propLabel, {String? to}) {
    final target = (to == null || to.isEmpty) ? '' : to;
    final text = target.isEmpty
        ? '$from 丢出$propLabel'
        : '$from向$target丢了$propLabel';
    return speak(text, force: true);
  }
  Future<void> startGame() => speak('游戏开始', force: true);
}
