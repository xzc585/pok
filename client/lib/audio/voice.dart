import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 中文语音播报（开心麻将/欢乐斗地主风格口播）
class Voice {
  Voice._();
  static final Voice instance = Voice._();

  final FlutterTts _tts = FlutterTts();
  bool enabled = true;
  bool _ready = false;
  String? _last;

  Future<void> init() async {
    try {
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.92);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.05);
      _ready = true;
    } catch (e) {
      debugPrint('tts init: $e');
      _ready = false;
    }
  }

  Future<void> speak(String text, {bool force = false}) async {
    if (!enabled || text.isEmpty) return;
    if (!_ready) await init();
    if (!_ready) return;
    if (!force && _last == text) return;
    _last = text;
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

  /// 激动感口播：ALL IN！
  Future<void> speakAllIn(String who) async {
    if (!enabled) return;
    if (!_ready) await init();
    if (!_ready) return;
    final text = who.isEmpty ? 'ALL IN！' : '$who，ALL IN！';
    _last = text;
    try {
      await _tts.stop();
      await _tts.setPitch(1.35);
      await _tts.setSpeechRate(1.05);
      await _tts.setVolume(1.0);
      await _tts.speak(text);
      // 恢复日常口播参数
      await _tts.setPitch(1.05);
      await _tts.setSpeechRate(0.92);
    } catch (e) {
      debugPrint('tts allin: $e');
    }
  }

  Future<void> yourTurn() => speak('轮到你了', force: true);
  Future<void> pleaseReady() => speak('请准备', force: true);
  Future<void> win(String name) => speak('$name，获胜', force: true);
  Future<void> prop(String from, String propLabel) =>
      speak('$from 丢出$propLabel', force: true);
  Future<void> startGame() => speak('游戏开始', force: true);
}
