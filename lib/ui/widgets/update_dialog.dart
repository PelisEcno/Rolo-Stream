import 'package:flutter/material.dart';

import '../../services/update_service.dart';
import '../theme/app_theme.dart';

/// Busca una actualización y, si hay, muestra el aviso. Con [force] (botón "Buscar
/// actualizaciones") avisa también cuando ya está al día.
Future<void> checkForUpdates(BuildContext context,
    {bool force = false, UpdateService? service}) async {
  final updates = service ?? UpdateService.instance;
  final update = await updates.check(force: force);
  if (!context.mounted) return;
  if (update == null) {
    if (force) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Tienes la última versión')));
    }
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: !update.mandatory,
    builder: (_) => UpdateDialog(update: update, service: updates),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.update, required this.service});

  final UpdateInfo update;
  final UpdateService service;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  double? _progress;
  String? _error;

  bool get _downloading => _progress != null && _error == null;

  Future<void> _install() async {
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      await widget.service.install(widget.update, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (mounted && !widget.update.mandatory) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo descargar la actualización. Inténtalo de nuevo.');
    }
  }

  Future<void> _later() async {
    await widget.service.skip(widget.update.version);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final size = update.downloadSize;
    return PopScope(
      canPop: !update.mandatory,
      child: AlertDialog(
        title: Text('Nueva versión ${update.version}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (update.mandatory)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('Esta actualización es necesaria para seguir usando la app.',
                      style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                ),
              Flexible(
                child: update.notes.isEmpty
                    ? const Text('Mejoras y correcciones.')
                    : SingleChildScrollView(child: ChangelogList(entries: update.notes, dense: true)),
              ),
              if (_progress != null) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress == 0 ? null : _progress),
                const SizedBox(height: 6),
                Text(
                  _progress! >= 1
                      ? 'Abriendo el instalador…'
                      : 'Descargando ${(_progress! * 100).round()} %'
                          '${size != null ? ' de ${(size / 1048576).toStringAsFixed(0)} MB' : ''}',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ],
            ],
          ),
        ),
        actions: [
          if (!update.mandatory)
            TextButton(onPressed: _downloading ? null : _later, child: const Text('Más tarde')),
          FilledButton(
            onPressed: _downloading ? null : _install,
            child: Text(_error != null ? 'Reintentar' : 'Actualizar'),
          ),
        ],
      ),
    );
  }
}

/// Lista de versiones con sus novedades.
class ChangelogList extends StatelessWidget {
  const ChangelogList({super.key, required this.entries, this.dense = false});

  final List<ChangelogEntry> entries;
  final bool dense;

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in entries) ...[
          Row(
            children: [
              Text('Versión ${e.version}',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: dense ? 14 : 16)),
              if (e.date != null) ...[
                const SizedBox(width: 8),
                Text(_date(e.date!), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          for (final n in e.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  ', style: TextStyle(color: AppColors.primary)),
                  Expanded(child: Text(n, style: const TextStyle(height: 1.35))),
                ],
              ),
            ),
          SizedBox(height: dense ? 10 : 18),
        ],
      ],
    );
  }
}

/// Todas las versiones publicadas (changelog de Firestore).
class ChangelogScreen extends StatelessWidget {
  const ChangelogScreen({super.key, this.service});

  final UpdateService? service;

  @override
  Widget build(BuildContext context) {
    final updates = service ?? UpdateService.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Novedades')),
      body: FutureBuilder<List<ChangelogEntry>>(
        future: updates.changelog(),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snap.data ?? const [];
          if (entries.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No se pudieron cargar las novedades.',
                    style: TextStyle(color: AppColors.textMuted)),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [ChangelogList(entries: entries)],
          );
        },
      ),
    );
  }
}
