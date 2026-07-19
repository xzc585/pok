import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../net/ws_client.dart';

/// 房间开麦：分片录音经 WebSocket 转发（降噪/降码率，与 H5 VoiceChat 对齐）
class VoiceRoom {
  VoiceRoom._();
  static final VoiceRoom instance = VoiceRoom._();

  static const _cfg = RecordConfig(
    encoder: AudioEncoder.aacLc,
    bitRate: 12000,
    sampleRate: 16000,
    numChannels: 1,
  );

  final AudioRecorder _rec = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  bool micOn = false;
  Timer? _tick;
  PokClient? _client;
  bool _chunkBusy = false;
  bool _playBusy = false;
  final List<(String, String)> _playQ = [];

  void bind(PokClient client) {
    _client = client;
  }

  Future<bool> toggle() async {
    if (micOn) {
      await stop();
      return false;
    }
    await start();
    return true;
  }

  Future<void> start() async {
    if (micOn) return;
    final client = _client;
    if (client == null) return;
    final ok = await _rec.hasPermission();
    if (!ok) {
      throw Exception('需要麦克风权限');
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/pok_mic.m4a';
    await _rec.start(_cfg, path: path);
    micOn = true;
    client.setMic(true);
    _tick?.cancel();
    // 稍长分片，减少切段噪声
    _tick = Timer.periodic(const Duration(milliseconds: 550), (_) {
      unawaited(_flushChunk(path));
    });
  }

  Future<void> _flushChunk(String path) async {
    if (!micOn || _chunkBusy) return;
    _chunkBusy = true;
    try {
      final p = await _rec.stop();
      if (p == null) return;
      final file = File(p);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        // 过小基本是静音头；过大跳过防卡顿
        if (bytes.length >= 900 &&
            bytes.length < 28000 &&
            _hasVoiceEnergy(bytes)) {
          _client?.sendVoiceChunk(base64Encode(bytes), mime: 'audio/mp4');
        }
        try {
          await file.delete();
        } catch (_) {}
      }
      if (micOn) {
        await _rec.start(_cfg, path: path);
      }
    } catch (e) {
      debugPrint('voice_room tick: $e');
      if (micOn) {
        try {
          await _rec.start(_cfg, path: path);
        } catch (_) {}
      }
    } finally {
      _chunkBusy = false;
    }
  }

  /// AAC 粗略能量门：跳过近静音块（减小嘶嘶）
  bool _hasVoiceEnergy(List<int> bytes) {
    if (bytes.length < 64) return false;
    // 跳过文件头，抽样看后半段方差
    final start = min(bytes.length ~/ 3, bytes.length - 32);
    var sum = 0;
    var sum2 = 0;
    var n = 0;
    for (var i = start; i < bytes.length; i += 3) {
      final v = bytes[i];
      sum += v;
      sum2 += v * v;
      n++;
    }
    if (n < 8) return false;
    final mean = sum / n;
    final variance = sum2 / n - mean * mean;
    return variance > 180; // 经验阈值：静音 AAC 方差很低
  }

  Future<void> stop() async {
    _tick?.cancel();
    _tick = null;
    micOn = false;
    try {
      await _rec.stop();
    } catch (_) {}
    _client?.setMic(false);
  }

  Future<void> playChunk(String b64, String mime) async {
    if (b64.isEmpty) return;
    _playQ.add((b64, mime));
    if (_playQ.length > 4) {
      _playQ.removeRange(0, _playQ.length - 4);
    }
    if (!_playBusy) unawaited(_drainPlay());
  }

  Future<void> _drainPlay() async {
    if (_playBusy) return;
    _playBusy = true;
    try {
      while (_playQ.isNotEmpty) {
        final (b64, mime) = _playQ.removeAt(0);
        try {
          final bytes = base64Decode(b64);
          if (bytes.length < 400) continue;
          final dir = await getTemporaryDirectory();
          final ext = mime.contains('webm')
              ? 'webm'
              : mime.contains('ogg')
                  ? 'ogg'
                  : 'm4a';
          final file = File(
              '${dir.path}/pok_rx_${DateTime.now().millisecondsSinceEpoch}.$ext');
          await file.writeAsBytes(Uint8List.fromList(bytes), flush: true);
          await _player.stop();
          await _player.setVolume(0.9);
          await _player.play(DeviceFileSource(file.path));
          // 等一小段避免叠放尖啸
          await Future<void>.delayed(const Duration(milliseconds: 420));
          try {
            await file.delete();
          } catch (_) {}
        } catch (e) {
          debugPrint('voice_room play: $e');
        }
      }
    } finally {
      _playBusy = false;
    }
  }
}
