import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/features/connection/connection_screen.dart';
import 'package:kv4p_ht/features/voice/voice_screen.dart';
import 'package:kv4p_ht/features/memories/memories_screen.dart';
import 'package:kv4p_ht/features/settings/settings_screen.dart';
import 'package:kv4p_ht/features/aprs/aprs_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const ProviderScope(
      child: KV4PHtApp(),
    ),
  );
}

class KV4PHtApp extends StatelessWidget {
  const KV4PHtApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KV4P-HT',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          centerTitle: true,
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          centerTitle: true,
        ),
      ),
      themeMode: ThemeMode.system,
      home: const AppNavigator(),
    );
  }
}

/// Main navigator that handles app-level navigation
class AppNavigator extends StatefulWidget {
  const AppNavigator({super.key});

  @override
  State<AppNavigator> createState() => _AppNavigatorState();
}

class _AppNavigatorState extends State<AppNavigator> {
  bool _isConnected = false;

  void _onConnected() {
    setState(() {
      _isConnected = true;
    });
  }

  void _onDisconnected() {
    setState(() {
      _isConnected = false;
    });
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const SettingsScreen(),
      ),
    );
  }

  void _openMemories() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const MemoriesScreen(),
      ),
    );
  }

  void _openAprs() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => AprsScreen(
          onBack: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isConnected) {
      return ConnectionScreen(
        onConnected: _onConnected,
      );
    }

    return VoiceScreen(
      onDisconnect: _onDisconnected,
      onOpenSettings: _openSettings,
      onOpenMemories: _openMemories,
      onOpenAprs: _openAprs,
    );
  }
}
