import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sox;

/// 内置离线中文声线（甜甜女声 / 清爽男声）
class OfflineVoiceEngine {
  OfflineVoiceEngine._();
  static final OfflineVoiceEngine instance = OfflineVoiceEngine._();

  static const femaleKey = 'builtin_sweet_f';
  static const maleKey = 'builtin_sweet_m';

  bool _inited = false;
  String? _root;
  sox.OfflineTts? _female;
  sox.OfflineTts? _male;
  final AudioPlayer _player = AudioPlayer();

  bool get ready => _inited && (_female != null || _male != null);

  List<Map<String, String>> get voices => [
        {
          'key': femaleKey,
          'label': '甜甜女声（内置）',
          'name': '甜甜女声',
          'locale': 'zh-CN',
          'gender': 'female',
          'identifier': femaleKey,
          'builtin': '1',
        },
        {
          'key': maleKey,
          'label': '清爽男声（内置）',
          'name': '清爽男声',
          'locale': 'zh-CN',
          'gender': 'male',
          'identifier': maleKey,
          'builtin': '1',
        },
      ];

  Future<void> init() async {
    if (_inited) return;
    try {
      sox.initBindings();
      final dir = await getApplicationSupportDirectory();
      _root = p.join(dir.path, 'tts_models');
      await _ensureModel(
        assetDir: 'assets/tts/vits-piper-zh_CN-xiao_ya-medium-int8',
        folder: 'xiao_ya',
      );
      await _ensureModel(
        assetDir: 'assets/tts/vits-piper-zh_CN-chaowen-medium-int8',
        folder: 'chaowen',
      );
      _female = _createTts('xiao_ya', 'zh_CN-xiao_ya-medium.onnx');
      _male = _createTts('chaowen', 'zh_CN-chaowen-medium.onnx');
      _inited = true;
      debugPrint('offline tts ready f=${_female != null} m=${_male != null}');
    } catch (e, st) {
      debugPrint('offline tts init failed: $e\n$st');
      _inited = false;
    }
  }

  Future<void> _ensureModel({
    required String assetDir,
    required String folder,
  }) async {
    final dest = Directory(p.join(_root!, folder));
    final marker = File(p.join(dest.path, 'tokens.txt'));
    if (await marker.exists()) return;
    await dest.create(recursive: true);
    final files = [
      'tokens.txt',
      'lexicon.txt',
      'phone.fst',
      'date.fst',
      'number.fst',
      if (folder == 'xiao_ya') 'zh_CN-xiao_ya-medium.onnx',
      if (folder == 'chaowen') 'zh_CN-chaowen-medium.onnx',
    ];
    for (final f in files) {
      try {
        final data = await rootBundle.load('$assetDir/$f');
        await File(p.join(dest.path, f)).writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      } catch (e) {
        debugPrint('tts asset miss $assetDir/$f: $e');
      }
    }
  }

  sox.OfflineTts? _createTts(String folder, String onnxName) {
    final base = p.join(_root!, folder);
    final model = p.join(base, onnxName);
    final lexicon = p.join(base, 'lexicon.txt');
    final tokens = p.join(base, 'tokens.txt');
    final rules = [
      p.join(base, 'phone.fst'),
      p.join(base, 'date.fst'),
      p.join(base, 'number.fst'),
    ].join(',');
    if (!File(model).existsSync()) return null;
    return sox.OfflineTts(
      sox.OfflineTtsConfig(
        model: sox.OfflineTtsModelConfig(
          vits: sox.OfflineTtsVitsModelConfig(
            model: model,
            lexicon: lexicon,
            tokens: tokens,
            dataDir: '',
            noiseScale: 0.6,
            noiseScaleW: 0.7,
            lengthScale: 1.0,
          ),
          numThreads: 2,
          debug: false,
          provider: 'cpu',
        ),
        ruleFsts: rules,
        maxNumSenetences: 1,
      ),
    );
  }

  sox.OfflineTts? _engineForKey(String? key, String? gender) {
    if (key == femaleKey || gender == 'female') return _female ?? _male;
    if (key == maleKey || gender == 'male') return _male ?? _female;
    return _female ?? _male;
  }

  Future<void> speak(
    String text, {
    String? key,
    String? gender,
    double speed = 1.0,
  }) async {
    if (!_inited) await init();
    final eng = _engineForKey(key, gender);
    if (eng == null || text.trim().isEmpty) return;
    try {
      final audio = eng.generate(text: text.trim(), sid: 0, speed: speed);
      if (audio.samples.isEmpty) return;
      final dir = await getTemporaryDirectory();
      final wav = p.join(
        dir.path,
        'pok_tts_${DateTime.now().millisecondsSinceEpoch}.wav',
      );
      sox.writeWave(
        filename: wav,
        samples: audio.samples,
        sampleRate: audio.sampleRate,
      );
      await _player.stop();
      await _player.play(DeviceFileSource(wav));
    } catch (e) {
      debugPrint('offline speak: $e');
      rethrow;
    }
  }
}
