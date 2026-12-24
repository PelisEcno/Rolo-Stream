import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rolostream/services/update_service.dart';
import 'package:rolostream/ui/screens/about_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Responde a GitHub y Firestore sin red.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.routes);
  final Map<String, String> routes;
  int githubCalls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? _, Future<void>? __) async {
    final url = options.uri.toString();
    if (url.contains('api.github.com')) githubCalls++;
    for (final e in routes.entries) {
      if (url.contains(e.key)) {
        return ResponseBody.fromString(e.value, 200, headers: {
          Headers.contentTypeHeader: ['application/json'],
        });
      }
    }
    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

const _release = '''{
  "tag_name": "v1.2.0",
  "html_url": "https://github.com/PelisEcno/Rolo-Stream/releases/tag/v1.2.0",
  "body": "- desde github",
  "assets": [
    {"name": "RoloStream-1.2.0.ipa", "browser_download_url": "https://x/ipa", "size": 10},
    {"name": "RoloStream-1.2.0.apk", "browser_download_url": "https://x/apk", "size": 20}
  ]
}''';

const _changelog = '''{"documents": [
  {"name": "projects/p/databases/(default)/documents/changelog/1.1.0",
   "fields": {"version": {"stringValue": "1.1.0"}, "notes": {"arrayValue": {"values": [{"stringValue": "vieja"}]}}}},
  {"name": "projects/p/databases/(default)/documents/changelog/1.2.0",
   "fields": {"version": {"stringValue": "1.2.0"}, "date": {"timestampValue": "2026-12-24T10:00:00Z"},
     "mandatory": {"booleanValue": false},
     "notes": {"arrayValue": {"values": [{"stringValue": "nueva A"}, {"stringValue": " "}, {"stringValue": "nueva B"}]}}}}
]}''';

UpdateService _service(_FakeAdapter adapter, String current) => UpdateService(
      dio: Dio()..httpClientAdapter = adapter,
      currentVersion: () async => AppVersion.tryParse(current)!,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('compara versiones sin importar la v ni el build', () {
    expect(AppVersion.tryParse('v1.10.0')! > AppVersion.tryParse('1.9.9+4100')!, isTrue);
    expect(AppVersion.tryParse('1.2')!, const AppVersion(1, 2, 0));
    expect(AppVersion.tryParse('beta'), isNull);
  });

  test('avisa de la versión nueva con el changelog de Firestore', () async {
    final adapter = _FakeAdapter({'api.github.com': _release, 'firestore.googleapis.com': _changelog});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final update = await _service(adapter, '1.1.0').check();
    expect(update, isNotNull);
    expect(update!.version, const AppVersion(1, 2, 0));
    expect(update.downloadUrl, 'https://x/apk');
    // Solo las versiones posteriores a la instalada, sin notas vacías.
    expect(update.notes.map((e) => e.version.toString()), ['1.2.0']);
    expect(update.notes.single.notes, ['nueva A', 'nueva B']);
    expect(update.notes.single.date, isNotNull);
  });

  test('al día: no avisa; y no consulta GitHub de nuevo antes de 6 h', () async {
    final adapter = _FakeAdapter({'api.github.com': _release, 'firestore.googleapis.com': _changelog});
    final svc = _service(adapter, '1.2.0');
    expect(await svc.check(), isNull);
    expect(await svc.check(), isNull);
    expect(adapter.githubCalls, 1);
    expect(await svc.check(force: true), isNull);
    expect(adapter.githubCalls, 2);
  });

  test('"Más tarde" omite esa versión salvo al buscar a mano', () async {
    final adapter = _FakeAdapter({'api.github.com': _release, 'firestore.googleapis.com': _changelog});
    final svc = _service(adapter, '1.1.0');
    await svc.skip(const AppVersion(1, 2, 0));
    expect(await svc.check(), isNull);
    expect(await svc.check(force: true), isNotNull);
  });

  test('sin entrada en Firestore usa la descripción del release', () async {
    final adapter = _FakeAdapter({'api.github.com': _release, 'firestore.googleapis.com': '{}'});
    final update = await _service(adapter, '1.1.0').check(force: true);
    expect(update!.notes.single.notes, ['desde github']);
  });

  test('elige el archivo de cada plataforma', () {
    final assets = [
      {'name': 'RoloStream-armeabi-v7a.apk'},
      {'name': 'RoloStream-arm64-v8a.apk'},
      {'name': 'RoloStream.ipa'},
    ];
    expect(UpdateService.pickAsset(assets, TargetPlatform.android)!['name'], 'RoloStream-arm64-v8a.apk');
    expect(UpdateService.pickAsset(assets, TargetPlatform.iOS)!['name'], 'RoloStream.ipa');
    expect(UpdateService.pickAsset(assets, TargetPlatform.linux), isNull);
  });

  test('appVersion coincide con pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(pubspec)!.group(1);
    expect(appVersion, version);
  });
}
