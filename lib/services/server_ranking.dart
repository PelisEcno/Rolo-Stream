import 'package:rolostream_core/rolostream_core.dart';

/// Extractores del proxy de más a menos confiable, según las pruebas con
/// `tool/probe_servers.dart`. Lo que no aparece va detrás.
const serverPriority = [
  'voe', 'byse', 'filemoon', 'mp4upload', 'yourupload', 'streamtape', 'mixdrop',
  'savefiles', 'doodstream', 'lulustream', 'okru', 'zilla', 'streamwish', 'vidhigh',
  'filelions', 'uqload', 'vidmoly', 'vidoza', 'streamhg', 'upnshare',
];

/// Ordena [servers]: primero el que el usuario estaba usando ([preferredName], o en su defecto
/// otro del mismo extractor [preferredHost]), después por [serverPriority]. Estable: a igual
/// puesto se respeta el orden de la fuente.
///
/// Los que no se pueden reproducir (sin extractor en el proxy y que no son video directo, p. ej.
/// Mega o los "Multilenguaje" de Cuevana) se quitan: solo hacían perder tiempo. Si no queda
/// ninguno se devuelven todos, para que la pantalla no diga "sin servidores".
List<VideoServer> rankServers(
  List<VideoServer> servers, {
  required String Function(VideoServer) hostOf,
  required bool Function(VideoServer) playable,
  String? preferredName,
  String? preferredHost,
}) {
  final hasExact = preferredName != null && servers.any((s) => s.nombre == preferredName);
  int score(VideoServer s) {
    if (hasExact && s.nombre == preferredName) return -2;
    if (!hasExact && preferredHost != null && hostOf(s) == preferredHost) return -1;
    if (!playable(s)) return 1000;
    final i = serverPriority.indexOf(hostOf(s));
    return i < 0 ? serverPriority.length : i;
  }

  final usable = servers.where(playable).toList();
  if (usable.isNotEmpty) servers = usable;
  final indexed = [for (var i = 0; i < servers.length; i++) (i, score(servers[i]), servers[i])];
  indexed.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
  return [for (final e in indexed) e.$3];
}
