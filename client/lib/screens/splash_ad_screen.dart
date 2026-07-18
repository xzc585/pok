import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../audio/sfx.dart';

/// 启动伪广告：假「窃取微信支付密码」动画 → 展示梗图 → 进入大厅
class SplashAdScreen extends StatefulWidget {
  final VoidCallback onFinished;

  const SplashAdScreen({super.key, required this.onFinished});

  @override
  State<SplashAdScreen> createState() => _SplashAdScreenState();
}

class _SplashAdScreenState extends State<SplashAdScreen>
    with TickerProviderStateMixin {
  late final AnimationController _progressCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _revealCtrl;
  late final Animation<double> _progress;
  late final Animation<double> _pulse;
  late final Animation<double> _imageFade;
  late final Animation<double> _imageScale;

  bool _showImage = false;
  bool _finished = false;
  int _statusIndex = 0;
  Timer? _statusTimer;
  Timer? _holdTimer;

  static const _statuses = [
    '正在连接微信服务器…',
    '正在定位支付模块…',
    '正在窃取微信支付密码…',
    '正在破解支付密钥…',
    '密码片段已捕获…',
    '即将完成…',
  ];

  @override
  void initState() {
    super.initState();
    _progressCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _revealCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );

    _progress = CurvedAnimation(parent: _progressCtrl, curve: Curves.easeInOutCubic);
    _pulse = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut);
    _imageFade = CurvedAnimation(parent: _revealCtrl, curve: Curves.easeOut);
    _imageScale = Tween<double>(begin: 1.08, end: 1.0).animate(
      CurvedAnimation(parent: _revealCtrl, curve: Curves.easeOutCubic),
    );

    _statusTimer = Timer.periodic(const Duration(milliseconds: 420), (_) {
      if (!mounted || _showImage) return;
      setState(() => _statusIndex = (_statusIndex + 1) % _statuses.length);
    });

    _progressCtrl.addStatusListener((s) {
      if (s == AnimationStatus.completed) _goToImage();
    });
    _progressCtrl.forward();
  }

  void _goToImage() {
    if (_showImage || _finished) return;
    setState(() => _showImage = true);
    _statusTimer?.cancel();
    _pulseCtrl.stop();
    _revealCtrl.forward(from: 0);
    // 梗图停留约 2 秒再进大厅
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 2000), _finish);
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _holdTimer?.cancel();
    _statusTimer?.cancel();
    widget.onFinished();
  }

  void _skip() {
    Sfx.instance.click();
    _finish();
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _statusTimer?.cancel();
    _progressCtrl.dispose();
    _pulseCtrl.dispose();
    _revealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07140E),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 阶段一：假窃取动画
          AnimatedOpacity(
            opacity: _showImage ? 0 : 1,
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOut,
            child: IgnorePointer(
              ignoring: _showImage,
              child: _buildHackPhase(),
            ),
          ),
          // 阶段二：梗图
          if (_showImage)
            FadeTransition(
              opacity: _imageFade,
              child: ScaleTransition(
                scale: _imageScale,
                child: _buildAdImage(),
              ),
            ),
          // 跳过
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 8, right: 10),
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _skip,
                    child: const SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(Icons.close, color: Colors.white70, size: 20),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHackPhase() {
    return AnimatedBuilder(
      animation: Listenable.merge([_progress, _pulse]),
      builder: (context, _) {
        final p = _progress.value.clamp(0.0, 1.0);
        final pct = (p * 100).floor();
        final pulse = 0.85 + _pulse.value * 0.15;
        return Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.2),
              radius: 1.15,
              colors: [Color(0xFF143D2A), Color(0xFF07140E)],
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  Transform.scale(
                    scale: pulse,
                    child: Container(
                      width: 88,
                      height: 88,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0x332E7D32),
                        border: Border.all(
                          color: Color.lerp(
                            const Color(0xFF66BB6A),
                            const Color(0xFFC9A227),
                            p,
                          )!,
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF2E7D32)
                                .withValues(alpha: 0.25 + _pulse.value * 0.2),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.lock_open_rounded,
                        size: 42,
                        color: Color.lerp(
                          const Color(0xFF81C784),
                          const Color(0xFFFFD54F),
                          p,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    '微信支付安全检测',
                    style: GoogleFonts.notoSansSc(
                      color: const Color(0xFFE8F5E9),
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    child: Text(
                      _statuses[_statusIndex],
                      key: ValueKey(_statusIndex),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.notoSansSc(
                        color: const Color(0xFFA5D6A7),
                        fontSize: 14,
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      height: 10,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0x332E7D32)),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: p,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    const Color(0xFF2E7D32),
                                    Color.lerp(
                                      const Color(0xFF66BB6A),
                                      const Color(0xFFC9A227),
                                      p,
                                    )!,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // 扫光
                          if (p > 0.02 && p < 0.98)
                            Align(
                              alignment: Alignment(-1 + 2 * p, 0),
                              child: Container(
                                width: 36,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.white.withValues(alpha: 0),
                                      Colors.white.withValues(alpha: 0.35),
                                      Colors.white.withValues(alpha: 0),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '$pct%',
                    style: GoogleFonts.robotoMono(
                      color: const Color(0xFFC9A227),
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _FakeHexLine(seed: pct),
                  const Spacer(flex: 3),
                  Text(
                    '广告 · 纯属娱乐',
                    style: GoogleFonts.notoSansSc(
                      color: const Color(0x6688A888),
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAdImage() {
    return Container(
      color: const Color(0xFF050A08),
      child: SafeArea(
        child: Column(
          children: [
            const Spacer(flex: 2),
            Text(
              '赞助商广告',
              style: GoogleFonts.notoSansSc(
                color: const Color(0xFF8FA88E),
                fontSize: 13,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 16),
            // 原图很小，限制显示尺寸避免被拉糊
            Container(
              width: 168,
              height: 168,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x55C9A227), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/images/splash_ad.jpg',
                fit: BoxFit.contain,
                alignment: Alignment.center,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => const Center(
                  child:
                      Icon(Icons.broken_image, color: Colors.white54, size: 40),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '广告',
              style: GoogleFonts.notoSansSc(
                color: Colors.white38,
                fontSize: 11,
                letterSpacing: 6,
              ),
            ),
            const Spacer(flex: 3),
          ],
        ),
      ),
    );
  }
}

class _FakeHexLine extends StatelessWidget {
  final int seed;
  const _FakeHexLine({required this.seed});

  @override
  Widget build(BuildContext context) {
    final rnd = math.Random(seed);
    final buf = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buf.write(rnd.nextInt(256).toRadixString(16).padLeft(2, '0'));
      if (i < 7) buf.write(' ');
    }
    return Text(
      buf.toString().toUpperCase(),
      style: GoogleFonts.robotoMono(
        color: const Color(0x5566BB6A),
        fontSize: 11,
        letterSpacing: 1.5,
      ),
    );
  }
}
