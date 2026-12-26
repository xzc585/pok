import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'voice.dart';

class Sfx {
  Sfx._();
  static final Sfx instance = Sfx._();

  late final AudioPlayer _player = AudioPlayer();
  bool enabled = true;

  Future<void> play(String name) async {
    if (!enabled) return;
    try {
      final p = AudioPlayer();
      await p.play(AssetSource('sounds/$name.wav'));
      p.onPlayerComplete.listen((_) => p.dispose());
    } catch (e) {
      debugPrint('sfx $name: $e');
      try {
        await _player.stop();
        await _player.play(AssetSource('sounds/$name.wav'));
      } catch (_) {}
    }
  }

  Future<void> click() => play('click');
  Future<void> fold() => play('fold');
  Future<void> check() => play('check');
  Future<void> call() => play('call');
  Future<void> raise() => play('raise');
  Future<void> allIn() => play('allin');
  Future<void> deal() => play('deal');
  Future<void> chip() => play('chip');
  Future<void> win() => play('win');
  Future<void> yourTurn() => play('your_turn');
  Future<void> join() => play('join');
  Future<void> chat() => play('chat');
  Future<void> propThrow() => play('prop_throw');
  Future<void> propHit() => play('prop_hit');
  Future<void> propNice() => play('prop_nice');

  Future<void> action(String? a, {String? name, bool withVoice = true}) async {
    switch (a) {
      case 'fold':
        await fold();
        break;
      case 'check':
        await check();
        break;
      case 'call':
        await call();
        break;
      case 'raise':
        await raise();
        break;
      case 'all_in':
        await allIn();
        break;
      case 'blind':
        await chip();
        return;
      default:
        return;
    }
    if (withVoice) await Voice.instance.action(a, name: name);
  }

  Future<void> prop(String prop) async {
    // 不 await 完整音效链，避免拖住后续 TTS；短延迟后交给语音队列
    unawaited(propThrow());
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (prop == 'flower' || prop == 'clap' || prop == 'beer') {
        unawaited(propNice());
      } else {
        unawaited(propHit());
      }
    });
  }
}
