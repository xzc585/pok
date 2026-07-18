import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/game_models.dart';

class PlayingCardWidget extends StatelessWidget {
  final CardModel? card;
  final double width;
  final bool faceDown;

  const PlayingCardWidget({
    super.key,
    this.card,
    this.width = 52,
    this.faceDown = false,
  });

  @override
  Widget build(BuildContext context) {
    final height = width * 1.4;
    if (faceDown || card == null) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1B3A4B), Color(0xFF0D2137)],
          ),
          border: Border.all(color: const Color(0xFFC9A227), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 4,
              offset: Offset(1, 2),
            ),
          ],
        ),
        child: Center(
          child: Text(
            'POK',
            style: GoogleFonts.playfairDisplay(
              color: const Color(0xFFC9A227),
              fontSize: width * 0.22,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    final color = card!.isRed ? const Color(0xFFB71C1C) : const Color(0xFF1A1A1A);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFFAF6EF),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFD0C8B8)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 4,
            offset: Offset(1, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            card!.label,
            style: GoogleFonts.libreBaskerville(
              color: color,
              fontSize: width * 0.28,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
          Text(
            card!.suitSymbol,
            style: TextStyle(
              color: color,
              fontSize: width * 0.26,
              height: 1,
            ),
          ),
          const Spacer(),
          Align(
            alignment: Alignment.bottomRight,
            child: Text(
              card!.suitSymbol,
              style: TextStyle(
                color: color,
                fontSize: width * 0.36,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
