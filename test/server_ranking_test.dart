import 'package:flutter_test/flutter_test.dart';
import 'package:rolostream/services/server_ranking.dart';
import 'package:rolostream/services/watch_progress_service.dart';
import 'package:rolostream_core/rolostream_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const servers = [
    VideoServer(nombre: 'Mega', url: 'https://mega.nz/x'),
    VideoServer(nombre: 'UPNShare', url: 'https://a.uns.bio/x'),
    VideoServer(nombre: 'Voe (Sub)', url: 'https://voe.sx/e/1'),
    VideoServer(nombre: 'Mp4upload', url: 'https://mp4upload.com/x'),
    VideoServer(nombre: 'Voe (Latino)', url: 'https://voe.sx/e/2'),
  ];
  String host(VideoServer s) =>
      s.nombre.replaceFirst(RegExp(r'\s*\(.*\)$'), '').toLowerCase();
  bool playable(VideoServer s) => host(s) != 'mega';
  List<String> names(List<VideoServer> l) => [for (final s in l) s.nombre];

  test('ordena por confiabilidad y quita lo que no se puede reproducir', () {
    expect(names(rankServers(servers, hostOf: host, playable: playable)),
        ['Voe (Sub)', 'Voe (Latino)', 'Mp4upload', 'UPNShare']);
  });

  test('si nada se puede reproducir, se muestran todos', () {
    expect(names(rankServers(servers.take(1).toList(), hostOf: host, playable: playable)), ['Mega']);
  });

  test('el servidor que se estaba usando va primero', () {
    expect(
        names(rankServers(servers,
            hostOf: host, playable: playable, preferredName: 'Voe (Latino)', preferredHost: 'voe'))
            .first,
        'Voe (Latino)');
    // Si ya no está con ese nombre, se prefiere otro del mismo extractor.
    expect(
        names(rankServers(servers,
            hostOf: host, playable: playable, preferredName: 'Mp4 HD', preferredHost: 'mp4upload'))
            .first,
        'Mp4upload');
  });

  test('el progreso recuerda el servidor, por episodio y por serie', () async {
    SharedPreferences.setMockInitialValues({});
    final svc = WatchProgressService();
    await svc.loadFor('p');
    await svc.save(
      sourceId: 'veranime', slug: 'pluto', numero: 3, titulo: 'Pluto', imagen: '',
      position: const Duration(minutes: 5), duration: const Duration(minutes: 24),
      server: 'Voe (Latino)', serverHost: 'voe',
    );
    expect(svc.preferredServer('veranime', 'pluto', 3)?.name, 'Voe (Latino)');
    expect(svc.preferredServer('veranime', 'pluto', 4)?.host, 'voe');
    expect(svc.preferredServer('veranime', 'otro', 1), isNull);

    final reloaded = WatchProgressService();
    await reloaded.loadFor('p');
    expect(reloaded.preferredServer('veranime', 'pluto', 3)?.name, 'Voe (Latino)');
  });
}
