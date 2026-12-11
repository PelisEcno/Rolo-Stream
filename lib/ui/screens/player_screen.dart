import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rolostream_core/rolostream_core.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../services/app_error.dart';
import '../../services/exo_engine.dart';
import '../../services/mdk_engine.dart';
import '../../services/mediaflow_service.dart';
import '../../services/source_registry.dart';
import '../../services/watch_progress_service.dart';
import '../theme/app_theme.dart';
import '../utils/episode_label.dart';
import '../widgets/anime_card.dart';
import '../widgets/debug_console.dart';
import '../widgets/engine_video.dart';
import '../widgets/frosted_panel.dart';
import '../widgets/premium_player.dart';

class PlayerScreen extends StatefulWidget {
  final String slug;
  final int numero;
  final String animeTitulo;
  final String imagen;
  final String? sourceId;

  const PlayerScreen({
    super.key,
    required this.slug,
    required this.numero,
    required this.animeTitulo,
    this.imagen = '',
    this.sourceId,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

const _mdkHosts = {'zilla', 'byse'};

bool get _androidUsesExo => defaultTargetPlatform == TargetPlatform.android;
bool get _linuxUsesFvp => defaultTargetPlatform == TargetPlatform.linux;

class _PlayerScreenState extends State<PlayerScreen> {
  late final SourcePlugin _source =
      pluginRegistry.byId(widget.sourceId ?? '') ?? pluginRegistry.active;

  // 🔥 DECLARAMOS SIN "final" PARA PODER REINICIAR EL REPRODUCTOR AL CAMBIAR DE SERVIDOR
  late Player _player;
  late VideoController _controller;

  VideoEngine? _alt;
  String? _altUrl;
  Map<String, String>? _altHeaders;
  final _altActive = ValueNotifier<bool>(_linuxUsesFvp);

  final _positions = StreamController<Duration>.broadcast();

  late final PlaybackWatchdog _watchdog = PlaybackWatchdog.withSource(
    position: _positions.stream,
    shouldWatch: () => _altActive.value
        ? _engine.playing.value && !_engine.completed
        : _player.state.playing && !_player.state.completed,
    reopen: (at) async {
      if (_guard.shouldFallBackToStart()) {
        await _openFromStart();
        return;
      }
      if (_altActive.value) {
        final stuck = _engine.position > at ? _engine.position : at;
        final target = stuck > _resume ? stuck : _resume;
        _log.add('[WARN] El video no avanza: se reabre en ${target.inSeconds}s');
        _watchdog.resetPosition();
        await _engine.open(_altUrl!, start: target, headers: _altHeaders);
        return;
      }
      final target = at > _resume ? at : _resume;
      _log.add('[WARN] El video no avanza: se reabre en ${target.inSeconds}s');
      await reopenAt(_player, _media!, target);
    },
    onGiveUp: () {
      if (!mounted) return;
      _errorShownAt = _currentPosition;
      setState(() => _playError = 'Se perdió la conexión con el servidor');
    },
  );
  Media? _media;

  late Duration _resume = WatchProgressService.instance
          .resumePoint(_source.id, widget.slug, widget.numero) ??
      Duration.zero;
  Timer? _progressTimer;
  ResumeGuard _guard = ResumeGuard(Duration.zero);

  Duration? _unreachedResume;
  bool _durationLogged = false;

  VideoEngine get _engine {
    final existing = _alt;
    if (existing != null) return existing;
    final VideoEngine engine = _androidUsesExo
        ? ExoEngine(onLog: _log.add)
        : MdkEngine(onLog: _log.add);
    engine.positionStream.listen((p) {
      if (_altActive.value) _positions.add(p);
    });
    engine.errors.listen(_onEngineError);
    return _alt = engine;
  }

  Duration get _currentPosition =>
      _altActive.value ? _engine.position : _player.state.position;
  Duration get _currentDuration =>
      _altActive.value ? _engine.duration : _player.state.duration;
  bool get _isPlaying =>
      _altActive.value ? _engine.playing.value : _player.state.playing;

  final _nextNumero = ValueNotifier<int?>(null);

  Future<void> _findNextEpisode() async {
    try {
      final detail = await _source.getAnime(widget.slug);
      final later = [
        for (final e in detail.episodios)
          if (e.numero > widget.numero) e.numero
      ]..sort();
      if (mounted && later.isNotEmpty) _nextNumero.value = later.first;
    } catch (_) {}
  }

  void _openEpisode(int numero) {
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(
        slug: widget.slug,
        numero: numero,
        animeTitulo: widget.animeTitulo,
        imagen: widget.imagen,
        sourceId: _source.id,
      ),
    ));
  }

  int _av1Errors = 0;
  int _av1ErrorsLogged = 0;

  List<VideoServer> _servers = [];
  int _selected = 0;
  bool _loading = true;
  bool _opening = false;
  String? _error;
  String? _playError;

  Timer? _errorTimer;
  Duration? _errorShownAt;

  final _log = DebugLog();
  bool _showConsole = false;

    @override
  @override
  void initState() {
    super.initState();
    
    // 🔥 CREAMOS EL REPRODUCTOR SIEMPRE (Para poder usarlo con VIP en Linux)
    _player = createPremiumPlayer(logLevel: MPVLogLevel.warn);
    _controller = createPremiumController(_player);

    // Los listeners solo se activan si NO es Linux (porque en Linux solo usamos media_kit para VIP)
    if (!_linuxUsesFvp) {
      _player.stream.error.listen(_onPlayerError);
      _player.stream.log.listen((l) {
        if (l.prefix == 'media_kit' && l.text.contains('_setProperty(osc')) return;
        if (l.prefix == 'ffmpeg' && DebugLog.isAv1ParserNoise(l.text)) {
          if (_av1Errors++ == 0) {
            _log.add('[WARN] Parser AV1: ${DebugLog.short(l.text, 120)} (se agrupan los siguientes)');
          }
          return;
        }
        final tag = l.level == 'error' || l.level == 'fatal' ? '[PLAYER]' : '[WARN]';
        _log.add('$tag mpv ${l.prefix}: ${DebugLog.short(l.text, 220)}');
      });
      _player.stream.position.listen((p) {
        if (!_altActive.value) _positions.add(p);
      });
    }
    
    _positions.stream.listen((pos) {
      final at = _errorShownAt;
      if (_playError != null && at != null && _isPlaying && pos - at > const Duration(seconds: 1)) {
        _errorShownAt = null;
        if (mounted) setState(() => _playError = null);
      }
    });
    _positions.stream.listen(_verifyResume);
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveProgress());
    _load();
    _findNextEpisode();
  }

  Future<void> _openFromStart() async {
    final saved = _resume;
    _log.add('[WARN] No arrancó en ${saved.inSeconds}s: se abre desde el inicio');
    _unreachedResume = saved;
    _resume = Duration.zero;
    _guard = ResumeGuard(Duration.zero);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content: Text('Este servidor no pudo retomar donde ibas: empieza desde el inicio. '
                'Con otro servidor puedes retomarlo.')));
    }
    if (_altActive.value) {
      _watchdog.resetPosition();
      await _engine.open(_altUrl!, headers: _altHeaders);
      return;
    }
    final old = _media!;
    _media = Media(old.uri, httpHeaders: old.httpHeaders);
    await _player.open(_media!);
  }

  void _onEngineError(String message) {
    _log.add('[PLAYER] ${DebugLog.short(message, 300)}');
    if (!mounted || !_altActive.value) return;
    _watchdog.stop();
    setState(() => _playError = message);
  }

  void _verifyResume(Duration position) {
    if (_watchdog.phase.value != PlaybackPhase.playing) return;
    final duration = _currentDuration;
    if (!_durationLogged) {
      _durationLogged = true;
      _log.add(duration > Duration.zero
          ? '[INFO] Duración: ${duration.inSeconds}s, arranca en ${position.inSeconds}s'
          : '[WARN] El servidor no informa la duración: no se puede guardar ni reanudar');
    }
    if (duration <= Duration.zero) return;
    final jump = _guard.check(position, DateTime.now());
    if (jump != null) {
      _log.add('[WARN] Arrancó en ${position.inSeconds}s en vez de ${jump.inSeconds}s: se salta (intento ${_guard.seeks})');
      _altActive.value ? _engine.seek(jump) : _player.seek(jump);
    } else if (_guard.gaveUp) {
      _guard.gaveUp = false;
      _log.add('[WARN] Este servidor no permitió saltar a ${_guard.target.inSeconds}s');
    }
  }

  void _saveProgress() {
    if (!mounted) return; 
    if (_av1Errors != _av1ErrorsLogged) {
      _av1ErrorsLogged = _av1Errors;
      _log.add('[WARN] Parser AV1: $_av1Errors errores; video en ${_currentPosition.inSeconds}s de ${_currentDuration.inSeconds}s');
    }
    if (_watchdog.phase.value != PlaybackPhase.playing) return;
    if (!_guard.done) return;
    final position = _currentPosition;
    if (position == _resume) return;
    _resume = position;
    final unreached = _unreachedResume;
    if (unreached != null) {
      if (position <= unreached) return;
      _unreachedResume = null;
    }
    WatchProgressService.instance.save(
      sourceId: _source.id,
      slug: widget.slug,
      numero: widget.numero,
      titulo: widget.animeTitulo,
      imagen: widget.imagen,
      position: position,
      duration: _currentDuration,
    );
  }

  void _onPlayerError(String e) {
    if (e.isEmpty) return;
    _log.add('[PLAYER] ${DebugLog.short(e, 300)}');
    final posAtError = _player.state.position;
    _errorTimer?.cancel();
    _errorTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      final advanced = _player.state.playing && _player.state.position - posAtError > const Duration(milliseconds: 500);
      if (advanced) {
        _log.add('[WARN] Error transitorio, la reproducción continúa');
        return;
      }
      _watchdog.stop();
      setState(() {
        _playError = e;
        _errorShownAt = _player.state.position;
      });
    });
  }

    @override
  void dispose() {
    _progressTimer?.cancel();
    // ... guardar progreso ...
    
    _errorTimer?.cancel();
    _watchdog.dispose();
    _log.dispose();
    _alt?.dispose();
    _altActive.dispose();
    _nextNumero.dispose();
    _positions.close();
  
    _player.dispose();
    
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final servers = await _source.getServers(widget.slug, widget.numero);
      if (!mounted) return;
      setState(() => _servers = servers);
      if (servers.isNotEmpty) await _select(0);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _mapServerNameToProxyHost(String serverName) {
    final name = serverName.replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '').trim().toLowerCase();
    switch (name) {
      case 'dsvplay':
      case 'playmogo':
        return 'doodstream';
      case 'lulu':
        return 'lulustream';
      case 'voe':
      case 'byse':
      case 'mp4upload':
      case 'yourupload':
        return name;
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

    String _friendlyPlayerError(String raw) => AppError.from(raw).message;

        Future<({String url, Map<String, String>? headers, String? streamUrl, String host})> _getProxiedUrl(VideoServer server) async {
    // 🔥 PARA VIP, USAMOS EL EXTRACTOR DE STREAMWISH COMO "TRUCO"
    String host = _mapServerNameToProxyHost(server.nombre);
    String urlToProxy = server.url;

            if (server.nombre.toLowerCase() == 'vip') {
      _log.add('[INFO] VIP en Linux: usando media_kit con URL directa y Referer');
      return (
        url: server.url,
        headers: {'Referer': 'https://hentaila.com/'},
        streamUrl: null,
        host: 'direct',
      );
    }
    // Si es un M3U8 directo y no es VIP, nos saltamos el proxy
    if (server.url.contains('.m3u8') && server.nombre.toLowerCase() != 'vip') {
      _log.add('[INFO] URL directa M3U8 detectada, saltando proxy: ${server.url}');
      return (url: server.url, headers: null, streamUrl: null, host: 'direct');
    }

    final direct = (
      url: server.url,
      headers: null as Map<String, String>?,
      streamUrl: null as String?,
      host: host,
    );
    
    if (!await MediaFlowService.ensureRunning()) throw AppError.engine;

    final proxyUrl = MediaFlowService.buildUrl(host, urlToProxy);
    _log.add('[REQUEST] GET host=$host (puente VIP) -> ${DebugLog.short(proxyUrl.replaceAll(MediaFlowService.apiPassword, '***'))}');

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      responseType: ResponseType.plain,
    ));
    try {
      final response = await dio.get<String>(proxyUrl);
      final body = response.data ?? '';
      final data = jsonDecode(body);
      final destUrl = data is Map ? data['destination_url'] : null;
      if (destUrl is String && destUrl.isNotEmpty) {
        _log.add('[SUCCESS] destination_url: ${DebugLog.short(destUrl)}');
        final map = data as Map;
        final headers = _extractHeaders(map['request_headers']);
        // 🔥 DEVOLVEMOS EL HEADER Referer DE HENTAILA PARA QUE EL CDN NO BLOQUEE
        final finalHeaders = headers ?? {};
        finalHeaders['Referer'] = 'https://hentaila.com/';
        
        return (url: destUrl, headers: finalHeaders, streamUrl: _absoluteProxyUrl(map['mediaflow_proxy_url']), host: host);
      }
    } catch (e) {
      _log.add('[ERROR] VIP (puente): ${DebugLog.short(e.toString(), 200)}');
    } finally {
      dio.close();
    }
    
    _log.add('[WARN] Fallback a URL directa para VIP');
    return direct;
  }
    String? _absoluteProxyUrl(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    if (raw.startsWith('http')) return raw;
    return '${MediaFlowService.proxyUrl}${raw.startsWith('/') ? '' : '/'}$raw';
  }

  Map<String, String>? _extractHeaders(Object? raw) {
    if (raw is! Map) return null;
    final lower = {for (final e in raw.entries) e.key.toString().toLowerCase(): e.value};
    final headers = <String, String>{
      if (lower['referer'] != null) 'Referer': lower['referer'].toString(),
      if (lower['user-agent'] != null) 'User-Agent': lower['user-agent'].toString(),
    };
    return headers.isEmpty ? null : headers;
  }

        Future<void> _select(int i) async {
    _errorTimer?.cancel();
    _errorShownAt = null;
    _watchdog.connecting();
    
    // Detener reproductor anterior
    try {
      await _player.stop();
      _alt?.stop();
    } catch (_) {}

    setState(() {
      _selected = i;
      _opening = true;
      _playError = null;
    });
    
    try {
      final video = await _getProxiedUrl(_servers[i]);
      if (!mounted || _selected != i) return;

      final playback = MediaFlowService.playbackUrl(
        host: video.host,
        directUrl: video.url,
        proxyUrl: video.streamUrl,
      );
      final viaProxy = playback.viaProxy;
      final finalUrl = playback.url;
      

      final isVip = video.url.contains('m3u8'); // 🔥 Detectamos VIP por la URL
      final useAlt = _androidUsesExo || 
                     (!isVip && _linuxUsesFvp) || 
                     (viaProxy && _mdkHosts.contains(video.host));
          
      final unreached = _unreachedResume;
      if (unreached != null && unreached > _resume) _resume = unreached;
      _unreachedResume = null;
      _durationLogged = false;
      
      if (useAlt) {
        try {
          await _openWithAlt(finalUrl, viaProxy ? null : video.headers);
          return;
        } catch (e) {
          if (_linuxUsesFvp) {
            _log.add('[WARN] FVP falló: $e');
            return;
          }
        }
      }
      
      _alt?.stop();
      _altActive.value = false;
      _guard = ResumeGuard(_resume);
      _media = Media(
        finalUrl,
        httpHeaders: viaProxy ? null : video.headers,
        start: _resume > Duration.zero ? _resume : null,
      );
      _watchdog.begin();
      await _player.open(_media!);
    } catch (e) {
      _log.add('[PLAYER] ${DebugLog.short(e.toString(), 300)}');
      _watchdog.stop();
      if (mounted && _selected == i) setState(() => _playError = e.toString());
    } finally {
      if (mounted && _selected == i) setState(() => _opening = false);
    }
  }

      Future<void> _openWithAlt(String url, Map<String, String>? headers) async {
    final engine = _engine;
    if (!_linuxUsesFvp) {
      await _player.stop();
    }
    _altUrl = url;
    _altHeaders = headers;
    _altActive.value = true;
    const margin = Duration(seconds: 30);
    _guard = ResumeGuard(_resume > margin ? _resume - margin : Duration.zero);
    
    // 🔥 ABRIR EL VIDEO
    await engine.open(url, start: _resume, headers: headers);
    
    // Solo activamos el Watchdog en iOS/Android (como acordamos)
    if (!_linuxUsesFvp) {
      _watchdog.begin();
    }
  }

  Widget _videoArea() {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _altActive,
            builder: (context, useMdk, _) => useMdk
                ? ValueListenableBuilder<int?>(
                    valueListenable: _nextNumero,
                    builder: (context, next, _) => EngineVideoView(
                      model: _engine,
                      surface: _engine.surface(),
                      phase: _watchdog.phase,
                      connectingLabel: 'Conectando al servidor...',
                      title: '${widget.animeTitulo} · ${episodeLabel(widget.numero)}',
                      onNext: next == null ? null : () => _openEpisode(next),
                    ),
                  )
                : PremiumVideo(
                    player: _player,
                    controller: _controller,
                    phase: _watchdog.phase,
                    live: false,
                    connectingLabel: 'Conectando al servidor...',
                  ),
          ),
          if (_playError != null && !_opening)
            Container(
              color: Colors.black87,
              padding: const EdgeInsets.all(16),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline_rounded, color: AppColors.textMuted, size: 36),
                  const SizedBox(height: 8),
                  Text(_friendlyPlayerError(_playError!), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _select(_selected),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('REINTENTAR'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return ErrorState(error: _error, onRetry: _load);
    if (_servers.isEmpty) return const EmptyState(icon: Icons.videocam_off_rounded, title: 'Sin servidores disponibles', subtitle: 'Este episodio aún no tiene reproductores.');
    
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 1100 ? _wideBody() : _mobileBody(),
    );
  }

  Widget _mobileBody() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _videoArea(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(widget.animeTitulo, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('${episodeLabel(widget.numero)} • ${episodeName(widget.numero)}', style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w600)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text('SERVIDORES', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
          ),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _serverChoices()),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _wideBody() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1600),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 7,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _videoArea(),
                    const SizedBox(height: 18),
                    Text(widget.animeTitulo, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('${episodeLabel(widget.numero)} • ${episodeName(widget.numero)}', style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const SizedBox(width: 32),
              SizedBox(
                width: 320,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: Opacity(
                          opacity: 0.6,
                          child: PosterImage(url: widget.imagen),
                        ),
                      ),
                    ),
                    FrostedPanel(
                      borderRadius: BorderRadius.circular(20),
                      tint: const Color(0xC914171C),
                      blur: 22,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('REPRODUCIR CON', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 14),
                            _serverChoices(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _serverChoices() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < _servers.length; i++)
          ChoiceChip(
            label: Text(_servers[i].nombre.isEmpty ? 'Servidor ${i + 1}' : _servers[i].nombre),
            selected: i == _selected,
            onSelected: (_) => _select(i),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(episodeName(widget.numero), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(widget.animeTitulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Consola de depuración',
            icon: Icon(Icons.bug_report_outlined, color: _showConsole ? AppColors.primary : null),
            onPressed: () => setState(() => _showConsole = !_showConsole),
          ),
          if (_servers.isNotEmpty)
            IconButton(
              tooltip: 'Abrir en navegador',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => launchUrl(Uri.parse(_servers[_selected].url), mode: LaunchMode.externalApplication),
            ),
        ],
      ),
      body: Stack(
        children: [
          _body(),
          if (_showConsole) DebugConsole(log: _log, onClose: () => setState(() => _showConsole = false)),
        ],
      ),
    );
  }
}