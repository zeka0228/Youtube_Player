import 'package:flutter/material.dart';

import 'screens/home_screen.dart';

void main() {
  runApp(const YoutubePlayerApp());
}

/// 앱 루트 — 다크 카드 테마. (기술명세서 §7)
class YoutubePlayerApp extends StatelessWidget {
  const YoutubePlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YouTube Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF0000), // YouTube red
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0F0F0F),
      ),
      home: const HomeScreen(),
    );
  }
}
