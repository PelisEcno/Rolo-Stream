import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'iptv/iptv_service.dart';
import 'services/auth_service.dart';
import 'services/favorites_service.dart';
import 'services/http_client.dart';
import 'services/mediaflow_service.dart';
import 'services/source_registry.dart';
import 'ui/screens/auth_gate.dart';
import 'ui/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Inicializar media_kit
  MediaKit.ensureInitialized();

  await HttpClientService.instance.init();
  await MediaFlowService.start();
  await initSourceRegistry();
  await FavoritesService.instance.load();
  await IPTVService.instance.load();
  await AuthService.instance.init();
  
  // 🔥 ENTORNO PARA FORZAR RENDERIZADO POR SOFTWARE EN LINUX
  // Esto evita el crash de "Lost connection" al crear la superficie de video
  runApp(const RoloStreamApp());
}

class RoloStreamApp extends StatefulWidget {
  const RoloStreamApp({super.key});

  @override
  State<RoloStreamApp> createState() => _RoloStreamAppState();
}

class _RoloStreamAppState extends State<RoloStreamApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(MediaFlowService.stop());
    super.dispose();
  }

  /// El sistema puede apagar el proxy en segundo plano: al volver, lo verificamos.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) MediaFlowService.ensureRunning();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RoloStream',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const AuthGate(),
    );
  }
}