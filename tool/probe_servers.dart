// Prueba cada fuente contra el proxy: servidores → extractor → manifiesto → segmento.
// Uso: dart run tool/probe_servers.dart [puerto] [fuente]
import 'dart:convert';
import 'dart:io';

import 'package:animeav1_plugin/animeav1_source.dart';
import 'package:animedlatino_plugin/animedlatino_source.dart';
import 'package:cuevana_plugin/cuevana_source.dart';
import 'package:hentaila_plugin/hentaila_source.dart';
import 'package:jkanime_plugin/jkanime_source.dart';
import 'package:latanime_plugin/latanime_source.dart';
import 'package:pelisplushd_plugin/pelisplushd_source.dart';
import 'package:rolostream_core/rolostream_core.dart';
import 'package:tioanime_plugin/tioanime_source.dart';
import 'package:veranime_plugin/veranime_source.dart';
import 'package:veranime_ninja_plugin/veranime_ninja_source.dart';

late String proxy;
const pass = 'changeme';

// Copia de la lógica de player_screen.dart (_mapServerNameToProxyHost / _proxyHostFor).
const extractors = {
  'city', 'filelions', 'filemoon', 'f16px', 'gupload', 'uqload', 'mixdrop', 'streamtape',
  'streamwish', 'supervideo', 'turbovidplay', 'vixcloud', 'okru', 'maxstream', 'lulustream',
  'vidmoly', 'vidoza', 'fastream', 'voe', 'streamhg', 'vidfast', 'byse', 'mp4upload',
  'upnshare', 'hexload', 'savefiles', 'zilla', 'yourupload', 'doodstream', 'vidhigh',
};
const domainHosts = {
  'dood': 'doodstream', 'ds2play': 'doodstream', 'dsvplay': 'doodstream',
  'playmogo': 'doodstream', 'lulu': 'lulustream', 'vidhide': 'streamwish',
  'streamwish': 'streamwish', 'swish': 'streamwish', 'filemoon': 'filemoon',
  'filelions': 'filelions', 'ok.ru': 'okru', 'voe': 'voe', 'mixdro': 'mixdrop',
  'streamtape': 'streamtape', 'mp4upload': 'mp4upload', 'yourupload': 'yourupload',
  'zilla': 'zilla', 'uqload': 'uqload', 'vidmoly': 'vidmoly', 'upns': 'upnshare',
  'hexload': 'hexload', 'savefiles': 'savefiles', 'byse': 'byse',
  'lplaygo': 'lulustream', 'luplaylu': 'lulustream', 'vibuxer': 'streamwish',
  'vidhigh': 'vidhigh', 'morencius': 'vidhigh',
};
String byName(String n) {
  final name = n.replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '').trim().toLowerCase();
  switch (name) {
    case 'dsvplay':
    case 'playmogo':
      return 'doodstream';
    case 'lulu':
      return 'lulustream';
    case 'vidhide':
    case 'nebula':
    case 'streamwish':
      return 'streamwish';
    case 'hls':
    case 'zilla':
      return 'zilla';
    default:
      return name;
  }
}

String hostFor(VideoServer s) {
  final n = byName(s.nombre);
  if (extractors.contains(n)) return n;
  final d = Uri.tryParse(s.url)?.host.toLowerCase() ?? '';
  for (final e in domainHosts.entries) {
    if (d.contains(e.key)) return e.value;
  }
  return n;
}

final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);

Future<(int, List<int>, Map<String, String>)> get(String url, {int max = 4096}) async {
  final req = await http.getUrl(Uri.parse(url));
  final res = await req.close().timeout(const Duration(seconds: 40));
  final bytes = <int>[];
  await for (final chunk in res.timeout(const Duration(seconds: 40))) {
    bytes.addAll(chunk);
    if (bytes.length >= max) break;
  }
  final h = <String, String>{};
  res.headers.forEach((k, v) => h[k] = v.join(','));
  return (res.statusCode, bytes, h);
}

String short(String s, [int n = 140]) {
  s = s.replaceAll(RegExp(r'\s+'), ' ');
  return s.length > n ? '${s.substring(0, n)}…' : s;
}

/// Sigue el manifiesto (master → variante) y pide el primer segmento.
Future<String> playCheck(String url) async {
  var (code, body, h) = await get(url, max: 200000);
  if (code != 200) return 'manifiesto HTTP $code ${short(utf8.decode(body, allowMalformed: true), 100)}';
  var text = utf8.decode(body, allowMalformed: true);
  if (!text.startsWith('#EXTM3U')) {
    final ct = h['content-type'] ?? '?';
    return body.length > 1000 ? 'OK stream directo ($ct, ${body.length}B+)' : 'no es m3u8 ($ct): ${short(text, 80)}';
  }
  String? next(String t) => t
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
  if (text.contains('#EXT-X-STREAM-INF')) {
    final v = Uri.parse(url).resolve(next(text)!).toString();
    (code, body, h) = await get(v, max: 400000);
    if (code != 200) return 'variante HTTP $code';
    text = utf8.decode(body, allowMalformed: true);
  }
  final seg = next(text);
  if (seg == null || seg.isEmpty) return 'playlist sin segmentos';
  final segUrl = Uri.parse(url).resolve(seg).toString();
  final (sc, sb, sh) = await get(segUrl, max: 20000);
  if (sc != 200 && sc != 206) return 'segmento HTTP $sc ${short(utf8.decode(sb, allowMalformed: true), 80)}';
  return 'OK segmento ${sb.length}B+ (${sh['content-type'] ?? '?'})';
}

Future<void> probe(SourcePlugin src) async {
  stdout.writeln('\n══════ ${src.name} (${src.id}) ══════');
  ({String slug, int numero})? ep;
  try {
    for (final r in await src.getLatestEpisodes()) {
      ep = src.parseEpisodeUrl(r.url);
      if (ep != null) break;
    }
  } catch (e) {
    stdout.writeln('  ✗ recientes: ${short('$e')}');
  }
  if (ep == null && src.id == 'veranime') ep = (slug: 'pluto', numero: 1);
  if (ep == null) {
    stdout.writeln('  ✗ no se pudo obtener un episodio');
    return;
  }
  stdout.writeln('  episodio: ${ep.slug} #${ep.numero}');
  List<VideoServer> servers;
  try {
    servers = await src.getServers(ep.slug, ep.numero);
  } catch (e) {
    stdout.writeln('  ✗ getServers: ${short('$e')}');
    return;
  }
  if (servers.isEmpty) stdout.writeln('  ✗ 0 servidores');
  for (final s in servers) {
    final host = hostFor(s);
    final tag = '${s.nombre.padRight(22)} host=${host.padRight(11)}';
    if (!extractors.contains(host)) {
      stdout.writeln('  – $tag sin extractor  ${short(s.url, 70)}');
      continue;
    }
    try {
      final u = Uri.parse(proxy).replace(path: '/extractor/video', queryParameters: {
        'host': host,
        'd': s.url,
        'api_password': pass,
      }).toString();
      final (code, body, _) = await get(u, max: 100000);
      final text = utf8.decode(body, allowMalformed: true);
      if (code != 200) {
        stdout.writeln('  ✗ $tag extractor HTTP $code ${short(text, 120)}\n      ${s.url}');
        continue;
      }
      final j = jsonDecode(text) as Map;
      var play = j['mediaflow_proxy_url'] as String?;
      if (play == null) {
        stdout.writeln('  ✗ $tag sin mediaflow_proxy_url');
        continue;
      }
      if (!play.startsWith('http')) play = '$proxy${play.startsWith('/') ? '' : '/'}$play';
      // Igual que MediaFlowService.playbackUrl: Zilla necesita estos headers extra.
      if (host == 'zilla') {
        final dest = Uri.parse(play).queryParameters['d'] ?? 'https://player.zilla-networks.com/';
        play = '$play&h_referer=${Uri.encodeComponent(dest)}&h_sec-fetch-dest=video'
            '&h_sec-fetch-mode=cors&h_sec-fetch-site=same-origin&h_accept=*%2F*';
      }
      final r = await playCheck(play);
      stdout.writeln('  ${r.startsWith('OK') ? '✓' : '✗'} $tag $r${r.startsWith('OK') ? '' : '\n      ${s.url}'}');
    } catch (e) {
      stdout.writeln('  ✗ $tag ${short('$e')}');
    }
  }
}

Future<void> main(List<String> args) async {
  proxy = 'http://127.0.0.1:${args.isNotEmpty ? args[0] : '8899'}';
  final only = args.length > 1 ? args[1] : null;
  final sources = <SourcePlugin>[
    LatanimeSource(), AnimeAV1Source(), JKAnimeSource(), CuevanaSource(),
    PelisPlusHDSource(), AnimedLatinoSource(), TioAnimeSource(), HentailaSource(),
    VeranimeSource(), VeranimeNinjaSource(),
  ];
  for (final s in sources) {
    if (only != null && s.id != only) continue;
    await probe(s);
  }
  http.close(force: true);
  exit(0);
}
