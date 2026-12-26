import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'audio/voice.dart';
import 'net/ws_client.dart';
import 'screens/lobby_screen.dart';
import 'screens/splash_ad_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const PokApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(Voice.instance.init());
  });
}

class PokApp extends StatefulWidget {
  const PokApp({super.key});

  @override
  State<PokApp> createState() => _PokAppState();
}

class _PokAppState extends State<PokApp> {
  final PokClient client = PokClient();
  bool _splashDone = false;

  @override
  void dispose() {
    client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'POK 德州扑克',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFC9A227),
          brightness: Brightness.dark,
          surface: const Color(0xFF0B1F16),
        ),
      ),
      home: Builder(builder: (context) {
        return AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: _splashDone
              ? LobbyScreen(client: client)
              : SplashAdScreen(
                  onFinished: () {
                    if (mounted && !_splashDone) {
                      setState(() => _splashDone = true);
                    }
                  },
                ),
        );
      }),
    );
  }
}
