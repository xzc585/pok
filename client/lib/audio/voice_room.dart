import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../net/ws_client.dart';

/// 房间开麦：完整分片录音经 WebSocket 转发；与口播可同时（口播时开麦声压低）
class VoiceRoom {
  VoiceRoom._();
  static final VoiceRoom instance = VoiceRoom._();

  static const _cfg = RecordConfig(
    encoder: AudioEncoder.aacLc,
    bitRate: 48000,
    sampleRate: 24000,
    numChannels: 1,
    autoGain: true,
    echoCancel: true,
    noiseSuppress: true,
    androidConfig: AndroidRecordConfig(
      // 通话源 + 降噪；legacy 更稳定地 flush 尾帧
      useLegacy: true,
      audioSource: AndroidAudioSource.voiceCommunication,
    ),
  );

  /// 分片时长（不含尾音垫）
  static const _chunkMs = 1200;
  /// 切段/闭麦前多录一段，避免最后一个字被 AAC stop 吃掉
  static const _trailMs = 320;
  static const _minBytes = 400;
  static const _maxBytes = 120000;
  static const _playTimeoutMs = 2800;
  /// 收端抖动缓冲：先攒 1～2 片再播，减少断续
  static const _jitterChunks = 2;
  static const _jitterWaitMs = 380;

  /// 开麦收听保持偏大；与口播同时时也保持大音量（口播侧压低）
  static const _volNormal = 1.0;
  static const _volWithTts = 1.0;

  final AudioRecorder _rec = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  bool micOn = false;
  bool _chunkBusy = false;
  /// 闭麦时若 flush 正忙，结束后再补一次 final flush
  bool _pendingStop = false;
  bool _playBusy = false;
  bool _playPrimed = false;
  final List<(String, String)> _playQ = [];
  String? _recPath;
  Directory? _tmpDir;
  int _recSeq = 0;
  StreamSubscription<void>? _completeSub;
  int _duckCount = 0;
  bool _audioReady = false;
  Timer? _chunkTimer;
  Timer? _jitterTimer;
  PokClient? _client;

  double get _vol => _duckCount > 0 ? _volWithTts : _volNormal;
  bool get isMixing => _duckCount > 0;
  bool get hasIncoming => _playBusy || _playQ.isNotEmpty;

  void bind(PokClient client) {
    _client = client;
  }

  Future<void> _ensureAudio() async {
    if (_audioReady) return;
    try {
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setVolume(_volNormal);
      await _player.setPlayerMode(PlayerMode.mediaPlayer);
      // 与口播混音，不独占音频焦点
      await _player.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            isSpeakerphoneOn: true,
            stayAwake: false,
            contentType: AndroidContentType.speech,
            usageType: AndroidUsageType.assistanceSonification,
            audioFocus: AndroidAudioFocus.none,
          ),
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playAndRecord,
            options: const {
              AVAudioSessionOptions.defaultToSpeaker,
              AVAudioSessionOptions.allowBluetooth,
              AVAudioSessionOptions.mixWithOthers,
              AVAudioSessionOptions.duckOthers,
            },
          ),
        ),
      );
      _audioReady = true;
    } catch (e) {
      debugPrint('voice_room audio ctx: $e');
      _audioReady = true;
    }
  }

  Future<Directory> _dir() async {
    return _tmpDir ??= await getTemporaryDirectory();
  }

  String _nextRecPath(Directory dir) {
    _recSeq++;
    return '${dir.path}/pok_mic_$_recSeq.m4a';
  }

  /// 口播开始：压低开麦收听音量，录音/播放都不停
  void beginTtsHold() {
    _duckCount++;
    unawaited(_player.setVolume(_vol));
  }

  void endTtsHold() {
    _duckCount = _duckCount > 0 ? _duckCount - 1 : 0;
    unawaited(_player.setVolume(_vol));
  }

  Future<bool> toggle() async {
    if (micOn) {
      await stop();
      return false;
    }
    await start();
    return true;
  }

  void _armChunkTimer() {
    _chunkTimer?.cancel();
    if (!micOn) return;
    _chunkTimer = Timer(const Duration(milliseconds: _chunkMs), () {
      unawaited(_flushChunk(finalChunk: false));
    });
  }

  Future<void> start() async {
    if (micOn) return;
    final client = _client;
    if (client == null) return;
    final ok = await _rec.hasPermission();
    if (!ok) {
      throw Exception('需要麦克风权限');
    }
    await _ensureAudio();
    final dir = await _dir();
    _recPath = _nextRecPath(dir);
    await _rec.start(_cfg, path: _recPath!);
    micOn = true;
    client.setMic(true);
    _armChunkTimer();
  }

  Future<void> _sendFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    try {
      await file.delete();
    } catch (_) {}
    if (bytes.length >= _minBytes && bytes.length < _maxBytes) {
      _client?.sendVoiceChunk(base64Encode(bytes), mime: 'audio/mp4');
    }
  }

  /// [finalChunk]=true 时闭麦：录完尾音后发送最后一片，不再重启
  Future<void> _flushChunk({required bool finalChunk}) async {
    if (_chunkBusy) {
      // 闭麦请求不能丢：等当前 flush 结束后再补 final
      if (finalChunk) _pendingStop = true;
      return;
    }
    if (!micOn && !finalChunk) return;
    final path = _recPath;
    if (path == null) return;
    _chunkBusy = true;
    _chunkTimer?.cancel();
    try {
      // 尾音垫：切段/闭麦前再录一小段，避免末字被吃
      await Future<void>.delayed(const Duration(milliseconds: _trailMs));
      if (!finalChunk && !micOn) return;

      String? stopped;
      try {
        stopped = await _rec.stop();
      } catch (e) {
        debugPrint('voice_room stop: $e');
      }

      // 尽快开下一段；若已请求闭麦则本片即为尾片，不再重启
      if (!finalChunk && micOn && !_pendingStop) {
        try {
          final dir = await _dir();
          _recPath = _nextRecPath(dir);
          await _rec.start(_cfg, path: _recPath!);
          _armChunkTimer();
        } catch (e) {
          debugPrint('voice_room restart: $e');
        }
      } else {
        _recPath = null;
      }

      final sendPath = stopped ?? path;
      await _sendFile(sendPath);
    } catch (e) {
      debugPrint('voice_room tick: $e');
      if (!finalChunk && micOn && !_pendingStop) {
        try {
          final dir = await _dir();
          _recPath = _nextRecPath(dir);
          await _rec.start(_cfg, path: _recPath!);
          _armChunkTimer();
        } catch (_) {}
      }
    } finally {
      _chunkBusy = false;
      if (_pendingStop) {
        _pendingStop = false;
        // 仅当已开下一段时才再刷尾片；否则当前片已是尾片
        if (_recPath != null) {
          await _flushChunk(finalChunk: true);
        }
      }
    }
  }

  Future<void> stop() async {
    _chunkTimer?.cancel();
    _chunkTimer = null;
    if (!micOn) {
      try {
        await _rec.stop();
      } catch (_) {}
      return;
    }
    if (_chunkBusy) {
      _pendingStop = true;
      while (_chunkBusy || _pendingStop) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } else {
      await _flushChunk(finalChunk: true);
    }
    micOn = false;
    _recPath = null;
    _client?.setMic(false);
  }

  void _kickPlay() {
    if (_playBusy) return;
    if (_playQ.isEmpty) return;
    if (_playPrimed || _playQ.length >= _jitterChunks) {
      _jitterTimer?.cancel();
      _jitterTimer = null;
      unawaited(_drainPlay());
      return;
    }
    _jitterTimer?.cancel();
    _jitterTimer = Timer(const Duration(milliseconds: _jitterWaitMs), () {
      _jitterTimer = null;
      if (!_playBusy && _playQ.isNotEmpty) unawaited(_drainPlay());
    });
  }

  Future<void> playChunk(String b64, String mime) async {
    if (b64.isEmpty) return;
    _playQ.add((b64, mime));
    if (_playQ.length > 10) {
      _playQ.removeRange(0, _playQ.length - 10);
    }
    _kickPlay();
  }

  Future<void> _drainPlay() async {
    if (_playBusy) return;
    _playBusy = true;
    _playPrimed = true;
    try {
      await _ensureAudio();
      while (_playQ.isNotEmpty) {
        final (b64, mime) = _playQ.removeAt(0);
        try {
          final bytes = base64Decode(b64);
          if (bytes.length < _minBytes) continue;
          final dir = await _dir();
          final ext = mime.contains('webm')
              ? 'webm'
              : mime.contains('ogg')
                  ? 'ogg'
                  : 'm4a';
          final file = File(
              '${dir.path}/pok_rx_${DateTime.now().microsecondsSinceEpoch}.$ext');
          await file.writeAsBytes(Uint8List.fromList(bytes), flush: true);
          await _player.setVolume(_vol);
          final done = Completer<void>();
          await _completeSub?.cancel();
          _completeSub = _player.onPlayerComplete.listen((_) {
            if (!done.isCompleted) done.complete();
          });
          // 不先 stop：直接切源，减少片间空洞
          await _player.play(DeviceFileSource(file.path));
          await done.future.timeout(
            const Duration(milliseconds: _playTimeoutMs),
            onTimeout: () {},
          );
          await _completeSub?.cancel();
          _completeSub = null;
          try {
            await file.delete();
          } catch (_) {}
        } catch (e) {
          debugPrint('voice_room play: $e');
        }
      }
    } finally {
      _playBusy = false;
      if (_playQ.isEmpty) {
        _playPrimed = false;
      } else {
        unawaited(_drainPlay());
      }
    }
  }
}
