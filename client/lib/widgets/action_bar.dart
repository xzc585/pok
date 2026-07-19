import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../audio/sfx.dart';
import '../models/game_models.dart';

class ActionBar extends StatefulWidget {
  final LegalActions legal;
  final int pot;
  final void Function(String action, {int? amount}) onAction;

  const ActionBar({
    super.key,
    required this.legal,
    required this.pot,
    required this.onAction,
  });

  @override
  State<ActionBar> createState() => _ActionBarState();
}

class _ActionBarState extends State<ActionBar> {
  double? _raiseTo;

  @override
  void didUpdateWidget(covariant ActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.legal.minRaise != widget.legal.minRaise ||
        oldWidget.legal.maxRaise != widget.legal.maxRaise) {
      _raiseTo = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final legal = widget.legal;
    final minR = legal.minRaise.toDouble();
    final maxR = legal.maxRaise.toDouble();
    final raiseCap = maxR >= minR ? maxR : minR;
    final raiseValue = (_raiseTo ?? minR).clamp(minR, raiseCap);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      decoration: const BoxDecoration(
        color: Color(0xE6102018),
        border: Border(top: BorderSide(color: Color(0x55C9A227))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (legal.raise && raiseCap >= minR) ...[
            if (raiseCap > minR)
              Row(
                children: [
                  _chipBtn('1/2底池', () {
                    final t = (widget.pot * 0.5)
                        .round()
                        .clamp(minR.round(), raiseCap.round());
                    setState(() => _raiseTo = t.toDouble());
                  }),
                  const SizedBox(width: 6),
                  _chipBtn('底池', () {
                    final t = widget.pot.clamp(minR.round(), raiseCap.round());
                    setState(() => _raiseTo = t.toDouble());
                  }),
                  const SizedBox(width: 6),
                  _chipBtn('最大', () => setState(() => _raiseTo = raiseCap)),
                ],
              ),
            Row(
              children: [
                Text(
                  '加注至 ${raiseValue.round()}',
                  style: GoogleFonts.notoSansSc(
                    color: const Color(0xFFE8D5A3),
                    fontSize: 13,
                  ),
                ),
                if (raiseCap > minR)
                  Expanded(
                    child: Slider(
                      value: raiseValue,
                      min: minR,
                      max: raiseCap,
                      divisions: ((raiseCap - minR) / 5).clamp(1, 100).round(),
                      activeColor: const Color(0xFFC9A227),
                      inactiveColor: const Color(0x55C9A227),
                      onChanged: (v) => setState(() => _raiseTo = v),
                    ),
                  )
                else
                  const Spacer(),
              ],
            ),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (legal.fold)
                _btn('弃牌', const Color(0xFF8B2942), () {
                  Sfx.instance.fold();
                  widget.onAction('fold');
                }),
              if (legal.check)
                _btn('过牌', const Color(0xFF2F5D50), () {
                  Sfx.instance.check();
                  widget.onAction('check');
                }),
              if (legal.call)
                _btn(
                  // 筹码不够跟满时：跟注全部剩余，进边池
                  legal.allIn || legal.raise
                      ? '跟注 ${legal.callAmount}'
                      : '跟注 ${legal.callAmount}（筹码不足）',
                  const Color(0xFF2F5D50),
                  () {
                    Sfx.instance.call();
                    widget.onAction('call');
                  },
                ),
              if (legal.raise)
                _btn('加注', const Color(0xFFB8860B), () {
                  Sfx.instance.raise();
                  widget.onAction('raise', amount: raiseValue.round());
                }),
              if (legal.allIn)
                _btn(
                  'ALL IN ${legal.maxRaise}',
                  const Color(0xFFB71C1C),
                  () {
                    Sfx.instance.allIn();
                    widget.onAction('all_in');
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chipBtn(String label, VoidCallback onTap) {
    return OutlinedButton(
      onPressed: () {
        Sfx.instance.click();
        onTap();
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFE8D5A3),
        side: const BorderSide(color: Color(0x66C9A227)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }

  Widget _btn(String label, Color color, VoidCallback onTap) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(
        label,
        style: GoogleFonts.notoSansSc(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    );
  }
}
