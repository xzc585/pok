import 'package:flutter/material.dart';

import '../audio/sfx.dart';
import '../audio/voice.dart';
import '../models/game_models.dart';
import '../storage/local_prefs.dart';

const _gold = Color(0xFFFFD881);
const _mint = Color(0xFFB6D5C4);

class TableTools extends StatelessWidget {
  const TableTools(
      {super.key,
      required this.room,
      required this.onClose,
      required this.onRules,
      required this.onHistory,
      required this.onInvite,
      required this.onChange,
      required this.autoReady,
      required this.onAutoReady});
  final RoomState room;
  final VoidCallback onClose, onRules, onHistory, onInvite, onChange;
  final bool autoReady;
  final ValueChanged<bool> onAutoReady;
  @override
  Widget build(BuildContext context) {
    final prefs = LocalPrefs.instance;
    void change(
        {bool? props, bool? strength, bool? chat, bool? voice, bool? sound}) {
      if (voice != null) Voice.instance.enabled = voice;
      if (sound != null) Sfx.instance.enabled = sound;
      prefs.saveTableOptions(
          showProps: props ?? prefs.showProps,
          showStrength: strength ?? prefs.showStrength,
          playVoiceChat: chat ?? prefs.playVoiceChat,
          announceActions: voice ?? prefs.announceActions,
          tableSounds: sound ?? prefs.tableSounds);
      onChange();
    }

    return Stack(fit: StackFit.expand, children: [
      ModalBarrier(
          color: const Color(0x96000806),
          dismissible: true,
          onDismiss: onClose,
          semanticsLabel: '关闭牌桌工具'),
      Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .87,
                maxWidth: 510),
            child: Material(
                color: const Color(0xFF0E2A22),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                      padding:
                          const EdgeInsets.only(left: 20, right: 6, top: 6),
                      child: Row(children: [
                        const Text('牌桌工具',
                            style: TextStyle(
                                color: _gold,
                                fontWeight: FontWeight.bold,
                                fontSize: 19)),
                        const Spacer(),
                        Text('第 ${room.handNumber} 手',
                            style: const TextStyle(color: _mint)),
                        IconButton(
                            tooltip: '关闭',
                            onPressed: onClose,
                            icon: const Icon(Icons.close, color: _mint)),
                      ])),
                  Flexible(
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                          child: Column(children: [
                            Row(children: [
                              _tile('牌局回顾', Icons.history_rounded, onHistory),
                              const SizedBox(width: 8),
                              _tile('邀请好友', Icons.person_add_alt_1_outlined,
                                  onInvite),
                              const SizedBox(width: 8),
                              _tile('玩法规则', Icons.menu_book_outlined, onRules),
                            ]),
                            const SizedBox(height: 10),
                            if (room.currentSeat != null &&
                                room.currentSeat == room.yourSeat)
                              const Text('轮到你行动，倒计时仍在继续',
                                  style: TextStyle(color: _gold)),
                            if (!room.isSpectator && room.yourSeat != null)
                              _option(Icons.skip_next_rounded, '自动准备下一手',
                                  autoReady, onAutoReady,
                                  detail: '仅本桌 · 结算 4 秒后准备，不自动下注'),
                            _option(Icons.style_outlined, '牌型提示和最佳五张',
                                prefs.showStrength, (v) => change(strength: v)),
                            _option(Icons.celebration_outlined, '互动特效与播报',
                                prefs.showProps, (v) => change(props: v)),
                            const Divider(color: Color(0x334EA786)),
                            _option(Icons.volume_up_outlined, '操作音效',
                                prefs.tableSounds, (v) => change(sound: v)),
                            _option(Icons.record_voice_over_outlined, '牌局和聊天朗读',
                                prefs.announceActions, (v) => change(voice: v)),
                            _option(Icons.headphones_rounded, '收听玩家语音',
                                prefs.playVoiceChat, (v) => change(chat: v)),
                          ]))),
                ])),
          )),
    ]);
  }

  Widget _tile(String title, IconData icon, VoidCallback onTap) => Expanded(
      child: Material(
          borderRadius: BorderRadius.circular(14),
          color: const Color(0xFF1C4437),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: onTap,
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 13, horizontal: 4),
                  child: Column(children: [
                    Icon(icon, color: _gold, size: 23),
                    const SizedBox(height: 6),
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(title,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 14))),
                  ])))));
  Widget _option(
          IconData icon, String label, bool value, ValueChanged<bool> set,
          {String? detail}) =>
      SwitchListTile.adaptive(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 2),
          secondary: Icon(icon, color: _mint, size: 21),
          title: Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 14)),
          subtitle: detail == null
              ? null
              : Text(detail,
                  style: const TextStyle(color: _mint, fontSize: 11)),
          value: value,
          activeThumbColor: _gold,
          activeTrackColor: const Color(0xFF326858),
          onChanged: set);
}
