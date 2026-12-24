import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Versión `mayor.menor.parche`. Ignora el prefijo `v` y el número de build (`+4100`).
@immutable
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static AppVersion? tryParse(String raw) {
    final m = RegExp(r'^\s*v?(\d+)(?:\.(\d+))?(?:\.(\d+))?').firstMatch(raw);
    if (m == null) return null;
    int part(int i) => int.tryParse(m.group(i) ?? '') ?? 0;
    return AppVersion(part(1), part(2), part(3));
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) => other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// Entrada del changelog (colección `changelog` de Firestore, un documento por versión).
@immutable
class ChangelogEntry {
  const ChangelogEntry({
    required this.version,
    required this.notes,
    this.date,
    this.mandatory = false,
  });

  final AppVersion version;
  final List<String> notes;
  final DateTime? date;

  /// No se puede omitir: el aviso no ofrece "Más tarde".
  final bool mandatory;

  /// Lee un documento de la API REST de Firestore (`{"fields": {"notes": {"arrayValue": …}}}`).
  static ChangelogEntry? fromFirestore(Map<String, dynamic> doc) {
    final fields = doc['fields'];
    if (fields is! Map) return null;
    String? str(String k) => (fields[k] as Map?)?['stringValue'] as String?;
    final docId = (doc['name'] as String? ?? '').split('/').last;
    final version = AppVersion.tryParse(str('version') ?? docId);
    if (version == null) return null;
    final values = ((fields['notes'] as Map?)?['arrayValue'] as Map?)?['values'] as List?;
    final notes = [
      for (final v in values ?? const [])
        if (v is Map && v['stringValue'] is String && (v['stringValue'] as String).trim().isNotEmpty)
          (v['stringValue'] as String).trim(),
    ];
    final ts = (fields['date'] as Map?)?['timestampValue'] as String?;
    return ChangelogEntry(
      version: version,
      notes: notes,
      date: ts == null ? null : DateTime.tryParse(ts)?.toLocal(),
      mandatory: (fields['mandatory'] as Map?)?['booleanValue'] == true,
    );
  }
}

/// Versión publicada en GitHub que es más nueva que la instalada.
@immutable
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.pageUrl,
    required this.notes,
    this.downloadUrl,
    this.downloadSize,
    this.mandatory = false,
  });

  final AppVersion version;

  /// Página del release, por si no hay archivo para esta plataforma.
  final String pageUrl;

  /// APK (Android) o IPA (iOS) del release.
  final String? downloadUrl;
  final int? downloadSize;

  /// Novedades de cada versión entre la instalada y esta, de la más nueva a la más vieja.
  final List<ChangelogEntry> notes;
  final bool mandatory;
}

/// Busca actualizaciones en los releases de GitHub y lee el changelog de Firestore.
class UpdateService {
  UpdateService({Dio? dio, Future<AppVersion> Function()? currentVersion})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {'User-Agent': 'RoloStream-Updater'},
            )),
        _currentVersion = currentVersion ?? _installedVersion;

  static final instance = UpdateService();

  static const repo = 'PelisEcno/Rolo-Stream';
  static const firebaseProject = 'rolostream-f12e5';

  /// Sin `force`, no se pregunta a GitHub más de una vez cada este tiempo (límite de 60/h por IP).
  static const checkInterval = Duration(hours: 6);

  static const _prefLastCheck = 'update_last_check';
  static const _prefSkipped = 'update_skipped_version';

  final Dio _dio;
  final Future<AppVersion> Function() _currentVersion;

  static Future<AppVersion> _installedVersion() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersion.tryParse(info.version) ?? const AppVersion(0, 0, 0);
  }

  Future<AppVersion> currentVersion() => _currentVersion();

  /// Changelog completo, de la versión más nueva a la más vieja. Vacío si Firestore no responde.
  Future<List<ChangelogEntry>> changelog() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://firestore.googleapis.com/v1/projects/$firebaseProject/databases/(default)/documents/changelog',
        queryParameters: {'pageSize': 100},
      );
      final docs = (res.data?['documents'] as List?) ?? const [];
      final entries = [
        for (final d in docs)
          if (d is Map<String, dynamic>) ChangelogEntry.fromFirestore(d),
      ].whereType<ChangelogEntry>().toList()
        ..sort((a, b) => b.version.compareTo(a.version));
      return entries;
    } catch (e) {
      debugPrint('Changelog no disponible: $e');
      return const [];
    }
  }

  /// Devuelve la actualización disponible, o `null` si ya está al día (o no se pudo consultar).
  /// Sin [force], respeta [checkInterval] y las versiones que el usuario decidió omitir.
  Future<UpdateInfo?> check({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    if (!force) {
      final last = prefs.getInt(_prefLastCheck);
      if (last != null &&
          now.difference(DateTime.fromMillisecondsSinceEpoch(last)) < checkInterval) {
        return null;
      }
    }

    final Map<String, dynamic>? release;
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$repo/releases/latest',
        options: Options(headers: const {'Accept': 'application/vnd.github+json'}),
      );
      release = res.data;
    } catch (e) {
      debugPrint('No se pudo consultar GitHub: $e');
      return null;
    }
    await prefs.setInt(_prefLastCheck, now.millisecondsSinceEpoch);
    if (release == null) return null;

    final latest = AppVersion.tryParse('${release['tag_name'] ?? ''}');
    final current = await currentVersion();
    if (latest == null || !(latest > current)) return null;

    final notes = (await changelog()).where((e) => e.version > current).toList();
    final mandatory = notes.any((e) => e.mandatory);
    if (!force && !mandatory && prefs.getString(_prefSkipped) == latest.toString()) return null;

    // Si Firestore aún no tiene la entrada, se usa la descripción del release.
    if (notes.every((e) => e.version != latest)) {
      final body = '${release['body'] ?? ''}'
          .split('\n')
          .map((l) => l.replaceFirst(RegExp(r'^\s*[-*•]\s*'), '').trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .toList();
      if (body.isNotEmpty) notes.insert(0, ChangelogEntry(version: latest, notes: body));
    }

    final asset = pickAsset(
      (release['assets'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? const [],
      defaultTargetPlatform,
    );
    return UpdateInfo(
      version: latest,
      pageUrl: '${release['html_url'] ?? 'https://github.com/$repo/releases/latest'}',
      downloadUrl: asset?['browser_download_url'] as String?,
      downloadSize: asset?['size'] as int?,
      notes: notes,
      mandatory: mandatory,
    );
  }

  /// El archivo del release para [platform]: `.apk` en Android (prefiere el universal o arm64),
  /// `.ipa` en iOS.
  @visibleForTesting
  static Map<String, dynamic>? pickAsset(List<Map<String, dynamic>> assets, TargetPlatform platform) {
    final ext = switch (platform) {
      TargetPlatform.android => '.apk',
      TargetPlatform.iOS => '.ipa',
      _ => null,
    };
    if (ext == null) return null;
    final matching = [
      for (final a in assets)
        if ('${a['name']}'.toLowerCase().endsWith(ext)) a,
    ];
    if (matching.isEmpty) return null;
    int rank(Map<String, dynamic> a) {
      final n = '${a['name']}'.toLowerCase();
      if (n.contains('universal')) return 0;
      if (n.contains('arm64')) return 1;
      if (n.contains('armeabi') || n.contains('x86')) return 3;
      return 2;
    }

    matching.sort((a, b) => rank(a).compareTo(rank(b)));
    return matching.first;
  }

  /// El usuario eligió "Más tarde": no se vuelve a avisar de esta versión (salvo obligatoria).
  Future<void> skip(AppVersion version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSkipped, version.toString());
  }

  /// Android: descarga el APK y abre el instalador. Otras plataformas: abre la descarga en el
  /// navegador (un IPA no se puede instalar desde la app).
  Future<void> install(UpdateInfo update, {void Function(double progress)? onProgress}) async {
    final url = update.downloadUrl;
    if (defaultTargetPlatform != TargetPlatform.android || url == null) {
      await launchUrl(Uri.parse(url ?? update.pageUrl), mode: LaunchMode.externalApplication);
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/rolostream-${update.version}.apk');
    final part = File('${file.path}.part');
    if (!await file.exists()) {
      await _dio.download(
        url,
        part.path,
        onReceiveProgress: (received, total) {
          final size = total > 0 ? total : (update.downloadSize ?? 0);
          if (size > 0) onProgress?.call((received / size).clamp(0.0, 1.0));
        },
        options: Options(receiveTimeout: const Duration(minutes: 10)),
      );
      // Solo un archivo completo lleva el nombre final: una descarga cortada no se instala.
      await part.rename(file.path);
    }
    onProgress?.call(1);
    final result = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    if (result.type != ResultType.done) {
      throw Exception('No se pudo abrir el instalador: ${result.message}');
    }
  }
}
