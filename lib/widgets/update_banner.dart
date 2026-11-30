import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/update_service.dart';
import '../theme/app_theme.dart';
import 'update_sheet.dart';

/// Tarjeta en Inicio que avisa cuando hay una nueva versión oficial de Aura.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final updateService = context.watch<UpdateService?>();
    final info = updateService?.available;
    if (updateService == null || !updateService.showBanner || info == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.pagePadding,
        vertical: AppTheme.space8,
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(
          AppTheme.space16,
          AppTheme.space8,
          AppTheme.space4,
          AppTheme.space16,
        ),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.system_update,
                  color: AppTheme.accent,
                  size: 24,
                ),
                const SizedBox(width: AppTheme.space12),
                Expanded(
                  child: Text(
                    'Aura ${info.versionName} disponible',
                    style: AppTheme.itemTitle,
                  ),
                ),
                IconButton(
                  tooltip: 'Ahora no',
                  onPressed: () => updateService.dismissBanner(),
                  constraints: const BoxConstraints.tightFor(
                    width: AppTheme.minTouch,
                    height: AppTheme.minTouch,
                  ),
                  icon: const Icon(
                    Icons.close,
                    color: AppTheme.textSecondary,
                    size: 20,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.space8),
            Padding(
              padding: const EdgeInsets.only(right: AppTheme.space12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.textPrimary,
                  foregroundColor: AppTheme.bg,
                  minimumSize: const Size(0, AppTheme.minTouch),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.space16,
                  ),
                  shape: const StadiumBorder(),
                  textStyle: AppTheme.label,
                ),
                onPressed: () => showUpdateSheet(context),
                child: const Text('Ver novedades'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
