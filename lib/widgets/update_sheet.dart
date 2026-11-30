import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/update_info.dart';
import '../services/update_service.dart';
import '../theme/app_theme.dart';

/// Abre la hoja inferior con las novedades y el flujo de actualización de Aura.
Future<void> showUpdateSheet(BuildContext context) {
  final service = Provider.of<UpdateService?>(context, listen: false);
  if (service == null || service.available == null) {
    return Future<void>.value();
  }
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppTheme.surfaceHigh,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppTheme.radiusLarge),
      ),
    ),
    builder: (_) => _UpdateSheet(service: service),
  );
}

class _UpdateSheet extends StatefulWidget {
  final UpdateService service;

  const _UpdateSheet({required this.service});

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.service.status == UpdateStatus.needsPermission) {
      unawaited(widget.service.retryInstall());
    }
  }

  String _formatSubtitle(UpdateInfo info) {
    final mb = (info.size / 1000000).toStringAsFixed(1);
    final date = info.publishedAt;
    if (date == null) return '$mb MB';
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year.toString().padLeft(4, '0');
    return '$mb MB · publicada el $day/$month/$year';
  }

  Widget _primaryButton({
    required String label,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.textPrimary,
          foregroundColor: AppTheme.bg,
          minimumSize: const Size(0, AppTheme.minTouch),
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.space24,
            vertical: AppTheme.space12,
          ),
          shape: const StadiumBorder(),
          textStyle: AppTheme.itemTitle,
        ),
        onPressed: onPressed,
        child: Text(label),
      ),
    );
  }

  Widget _buildProgressSection({
    required double value,
    required String label,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: value.clamp(0.0, 1.0),
          color: AppTheme.accent,
          backgroundColor: AppTheme.outline,
          minHeight: AppTheme.space4,
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        ),
        const SizedBox(height: AppTheme.space12),
        Text(
          label,
          style: AppTheme.itemSubtitle.copyWith(color: AppTheme.textPrimary),
        ),
      ],
    );
  }

  Widget _buildStatusControls(UpdateService service) {
    switch (service.status) {
      case UpdateStatus.error:
        final errorText = service.errorMessage?.trim();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (errorText != null && errorText.isNotEmpty) ...[
              Text(
                errorText,
                style: AppTheme.itemSubtitle.copyWith(color: AppTheme.danger),
              ),
              const SizedBox(height: AppTheme.space12),
            ],
            _primaryButton(
              label: 'Reintentar',
              onPressed: () => service.retryInstall(),
            ),
          ],
        );
      case UpdateStatus.downloading:
        final percent = (service.progress.clamp(0.0, 1.0) * 100).round();
        return _buildProgressSection(
          value: service.progress,
          label: 'Descargando… $percent %',
        );
      case UpdateStatus.verifying:
        return _buildProgressSection(
          value: 1.0,
          label: 'Verificando…',
        );
      case UpdateStatus.installing:
        return _buildProgressSection(
          value: 1.0,
          label: 'Abriendo el instalador…',
        );
      case UpdateStatus.needsPermission:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Para actualizar, permite que Aura instale aplicaciones. Solo se usa para sus propias actualizaciones.',
              style: AppTheme.itemSubtitle.copyWith(
                color: AppTheme.textPrimary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: AppTheme.space16),
            _primaryButton(
              label: 'Permitir',
              onPressed: () => service.openInstallPermissionSettings(),
            ),
          ],
        );
      case UpdateStatus.readyToInstall:
        return _primaryButton(
          label: 'Instalar',
          onPressed: () => service.retryInstall(),
        );
      case UpdateStatus.checking:
        return const Text(
          'Buscando actualizaciones…',
          style: AppTheme.itemSubtitle,
        );
      case UpdateStatus.available:
      case UpdateStatus.idle:
      case UpdateStatus.upToDate:
      case UpdateStatus.notOfficial:
        return _primaryButton(
          label: 'Actualizar',
          onPressed: () => service.downloadAndInstall(),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) {
        final info = widget.service.available;
        final notes = info?.notesFor('es') ?? const <String>[];

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.9,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.pagePadding,
                AppTheme.space8,
                AppTheme.pagePadding,
                AppTheme.space24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: AppTheme.chipHeight,
                      height: AppTheme.space4,
                      decoration: BoxDecoration(
                        color: AppTheme.outline,
                        borderRadius: BorderRadius.circular(
                          AppTheme.radiusSmall,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppTheme.space12),
                  if (info == null) ...[
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Aura está al día',
                            style: AppTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cerrar',
                          onPressed: () => Navigator.pop(context),
                          constraints: const BoxConstraints.tightFor(
                            width: AppTheme.minTouch,
                            height: AppTheme.minTouch,
                          ),
                          icon: const Icon(
                            Icons.close,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Aura ${info.versionName}',
                                style: AppTheme.titleLarge,
                              ),
                              const SizedBox(height: AppTheme.space4),
                              Text(
                                _formatSubtitle(info),
                                style: AppTheme.itemSubtitle,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cerrar',
                          onPressed: () => Navigator.pop(context),
                          constraints: const BoxConstraints.tightFor(
                            width: AppTheme.minTouch,
                            height: AppTheme.minTouch,
                          ),
                          icon: const Icon(
                            Icons.close,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.space16),
                    const Divider(color: AppTheme.outline, height: 1),
                    const SizedBox(height: AppTheme.space16),
                    if (notes.isNotEmpty) ...[
                      for (final note in notes)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppTheme.space8,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '•',
                                style: AppTheme.itemSubtitle.copyWith(
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(width: AppTheme.space8),
                              Expanded(
                                child: Text(
                                  note,
                                  style: AppTheme.itemSubtitle.copyWith(
                                    color: AppTheme.textPrimary,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: AppTheme.space16),
                    ],
                    _buildStatusControls(widget.service),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
