import 'package:flutter/material.dart';

import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GreenLinkApp());
}

class GreenLinkApp extends StatefulWidget {
  const GreenLinkApp({super.key});

  @override
  State<GreenLinkApp> createState() => _GreenLinkAppState();
}

class _GreenLinkAppState extends State<GreenLinkApp> {
  bool _english = false;

  void toggleLanguage() => setState(() => _english = !_english);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GREENLINK',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF080D12),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF20D889),
          brightness: Brightness.dark,
          surface: const Color(0xFF111A22),
        ),
        fontFamily: 'Roboto',
      ),
      home: HomeScreen(english: _english, onToggleLanguage: toggleLanguage),
    );
  }
}
