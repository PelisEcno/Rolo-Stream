import 'lib/hentaila_plugin.dart';

void main() async {
  print('--- INICIANDO PRUEBAS DEL PLUGIN HENTAILA ---');
  final plugin = HentailaPlugin();

  // 1. Probar Búsqueda
  print('\n[1] Probando search("ntr")...');
  try {
    final results = await plugin.search('ntr');
    print('✅ Resultados encontrados: ${results.length}');
    if (results.isNotEmpty) {
      print(' - Primer resultado: ${results.first.nombre} (${results.first.url})');
    }
  } catch (e, stack) {
    print('❌ Error en search: $e\n$stack');
  }

  // 2. Probar getAnime (usando el slug de la captura)
  print('\n[2] Probando getAnime("shachiku-cinderella")...');
  try {
    final anime = await plugin.getAnime('shachiku-cinderella');
    print('✅ Título: ${anime.titulo}');
    print('✅ Sinopsis: ${anime.sinopsis.substring(0, 50)}...');
    print('✅ Episodios: ${anime.episodios.length}');
    print('✅ Géneros: ${anime.generos.join(", ")}');
  } catch (e, stack) {
    print('❌ Error en getAnime: $e\n$stack');
  }

  // 3. Probar getServers
  print('\n[3] Probando getServers("shachiku-cinderella", 1)...');
  try {
    final servers = await plugin.getServers('shachiku-cinderella', 1);
    print('✅ Servidores encontrados: ${servers.length}');
    for (var s in servers) {
      print(' - ${s.nombre}: ${s.url}');
    }
  } catch (e, stack) {
    print('❌ Error en getServers: $e\n$stack');
  }

  print('\n--- PRUEBAS TERMINADAS ---');
}
