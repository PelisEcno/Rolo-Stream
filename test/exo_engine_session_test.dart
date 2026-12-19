import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rolostream/services/exo_engine.dart';

/// Una apertura vieja no puede arrancar el video después de un `stop` u otro `open`: eso dejaba
/// dos reproducciones sonando a la vez al volver de segundo plano.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.rolostream/exo');
  const events = MethodChannel('com.rolostream/exo/events');

  late List<String> opened;
  late Completer<void> gate;

  setUp(() {
    opened = [];
    gate = Completer<void>()..complete();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'create':
          return 1;
        case 'volume':
          // Simula el canal lento: aquí se cuela el `stop` o el siguiente `open`.
          await gate.future;
          return null;
        case 'open':
          opened.add((call.arguments as Map)['url'] as String);
          return null;
      }
      return null;
    });
  });

  test('stop durante open cancela la apertura', () async {
    final engine = ExoEngine();
    gate = Completer<void>();
    final pending = engine.open('http://a');
    await Future<void>.delayed(Duration.zero);
    engine.stop();
    gate.complete();
    await pending;
    expect(opened, isEmpty);
  });

  test('de dos aperturas encimadas solo vale la última', () async {
    final engine = ExoEngine();
    gate = Completer<void>();
    final first = engine.open('http://viejo');
    await Future<void>.delayed(Duration.zero);
    final second = engine.open('http://nuevo');
    gate.complete();
    await Future.wait([first, second]);
    expect(opened, ['http://nuevo']);
  });
}
