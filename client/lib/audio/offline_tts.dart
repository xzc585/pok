import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sox;

import 'voice_room.dart';

/// 内置小雅：仅作系统声线不可用时的备用
class OfflineVoiceEngine {
  OfflineVoiceEngine._();
  static final OfflineVoiceEngine instance = OfflineVoiceEngine._();

  static const femaleKey = 'builtin_xiao_ya';

  bool _inited = false;
  String? _root;
  sox.OfflineTts? _female;
  final AudioPlayer _player = AudioPlayer();
  final List<String> _queue = [];
  bool _playing = false;

  bool get ready => _inited && _female != null;

  List<Map<String, String>> get voices => [
        {
          'key': femaleKey,
          'label': '小雅（内置备用）',
          'name': '小雅',
          'locale': 'zh-CN',
          'gender': 'female',
          'identifier': femaleKey,
          'builtin': '1',
        },
      ];

  bool isBuiltinKey(String? key) => key == femaleKey;

  Future<void> init() async {
    if (_inited && _female != null) return;
    try {
      sox.initBindings();
      await _player.setPlayerMode(PlayerMode.mediaPlayer);
      await _player.setReleaseMode(ReleaseMode.stop);
      try {
        await _player.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              isSpeakerphoneOn: true,
              contentType: AndroidContentType.speech,
              usageType: AndroidUsageType.assistanceAccessibility,
              // 播报期间拿住焦点，避免被开麦切段截成单字
              audioFocus: AndroidAudioFocus.gainTransient,
            ),
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playback,
              options: const {
                AVAudioSessionOptions.duckOthers,
              },
            ),
          ),
        );
      } catch (_) {}
      final dir = await getApplicationSupportDirectory();
      _root = p.join(dir.path, 'tts_models');
      await _ensureModel(
        assetDir: 'assets/tts/vits-piper-zh_CN-xiao_ya-medium-int8',
        folder: 'xiao_ya',
        onnx: 'zh_CN-xiao_ya-medium.onnx',
      );
      _female = _createTts('xiao_ya', 'zh_CN-xiao_ya-medium.onnx');
      _inited = true;
      debugPrint('offline tts ready=${_female != null}');
    } catch (e, st) {
      debugPrint('offline tts init failed: $e\n$st');
      _inited = false;
    }
  }

  Future<void> _ensureModel({
    required String assetDir,
    required String folder,
    required String onnx,
  }) async {
    final dest = Directory(p.join(_root!, folder));
    final marker = File(p.join(dest.path, onnx));
    if (await marker.exists() && await marker.length() > 1000) return;
    await dest.create(recursive: true);
    for (final f in [
      'tokens.txt',
      'lexicon.txt',
      'phone.fst',
      'date.fst',
      'number.fst',
      onnx,
    ]) {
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
    if (!File(model).existsSync()) return null;
    return sox.OfflineTts(
      sox.OfflineTtsConfig(
        model: sox.OfflineTtsModelConfig(
          vits: sox.OfflineTtsVitsModelConfig(
            model: model,
            lexicon: p.join(base, 'lexicon.txt'),
            tokens: p.join(base, 'tokens.txt'),
            dataDir: '',
            noiseScale: 0.55,
            noiseScaleW: 0.65,
            lengthScale: 1.18,
          ),
          numThreads: 1,
          debug: false,
          provider: 'cpu',
        ),
        ruleFsts: [
          p.join(base, 'phone.fst'),
          p.join(base, 'date.fst'),
          p.join(base, 'number.fst'),
        ].join(','),
        maxNumSenetences: 12,
        silenceScale: 0.25,
      ),
    );
  }

  String _normalize(String text) {
    var t = text.trim().replaceAll(RegExp(r'\s+'), '');
    if (t.isEmpty) return t;
    if (!RegExp(r'[。！？.!?]$').hasMatch(t)) t = '$t。';
    return t;
  }

  /// 入队播报；整段队列播完再放开开麦，避免中途被截成单字
  Future<bool> speak(String text, {double speed = 0.92}) async {
    if (!_inited || _female == null) await init();
    if (_female == null) return false;
    final t = _normalize(text);
    if (t.isEmpty) return false;
    _queue.add(t);
    unawaited(_drain(speed));
    return true;
  }

  Future<void> _drain(double speed) async {
    if (_playing) return;
    _playing = true;
    VoiceRoom.instance.beginTtsHold();
    try {
      while (_queue.isNotEmpty) {
        final text = _queue.removeAt(0);
        await _playOne(text, speed);
      }
    } finally {
      VoiceRoom.instance.endTtsHold();
      _playing = false;
      if (_queue.isNotEmpty) unawaited(_drain(speed));
    }
  }

  Future<void> _playOne(String text, double speed) async {
    try {
      final audio = _female!.generate(text: text, sid: 0, speed: speed);
      if (audio.samples.isEmpty) {
        debugPrint('offline tts empty samples for: $text');
        return;
      }
      // 头尾静音，避免首字被切 / 末字被截
      final head = (audio.sampleRate * 0.08).round();
      final tail = (audio.sampleRate * 0.55).round();
      final samples = Float32List(head + audio.samples.length + tail);
      samples.setAll(head, audio.samples);
      final dir = await getTemporaryDirectory();
      final wav = p.join(
        dir.path,
        'pok_tts_${DateTime.now().millisecondsSinceEpoch}.wav',
      );
      sox.writeWave(
        filename: wav,
        samples: samples,
        sampleRate: audio.sampleRate,
      );
      final file = File(wav);
      if (!await file.exists() || await file.length() < 200) {
        debugPrint('offline tts wav bad');
        return;
      }

      final done = Completer<void>();
      StreamSubscription<void>? subComplete;
      StreamSubscription<PlayerState>? subState;
      subComplete = _player.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });
      subState = _player.onPlayerStateChanged.listen((s) {
        if (s == PlayerState.completed && !done.isCompleted) done.complete();
      });
      try {
        try {
          await _player.stop();
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await _player.setVolume(1.0);
        await _player.play(DeviceFileSource(wav));
        final estMs =
            (samples.length * 1000 ~/ audio.sampleRate) + 400;
        final minMs = 400 + text.length * 160;
        await done.future.timeout(
          Duration(milliseconds: estMs > minMs ? estMs : minMs),
          onTimeout: () {},
        );
        // 句间再留一点空隙，减少连播抢焦点
        await Future<void>.delayed(const Duration(milliseconds: 80));
      } finally {
        await subComplete.cancel();
        await subState.cancel();
        try {
          await file.delete();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('offline speak: $e');
    }
  }
}
