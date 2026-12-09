import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/runtime_config_provider.dart';

/// Displays a clean maintenance screen when server maintenance mode is enabled
/// (unless the current user is in the tester allowlist, in which case a small
/// banner is shown at the top).
class MaintenanceGate extends StatelessWidget {
  final Widget child;

  const MaintenanceGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Consumer<RuntimeConfigProvider>(
      builder: (context, cfg, _) {
        final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'ru';
        final isRu = lang.toLowerCase().startsWith('ru');

        if (cfg.isMaintenanceBlocking) {
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          return Material(
            color: theme.scaffoldBackgroundColor,
            child: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.construction_rounded,
                            size: 36,
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          isRu ? 'Технические работы' : 'Scheduled Maintenance',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          cfg.maintenanceMessage(lang),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurface.withValues(alpha: 0.78),
                            height: 1.4,
                          ),
                        ),
                        if (cfg.estimatedEndAt.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              isRu
                                  ? 'Ориентировочно: ${cfg.estimatedEndAt}'
                                  : 'ETA: ${cfg.estimatedEndAt}',
                              style: theme.textTheme.labelMedium,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          onPressed: cfg.isLoading ? null : () => cfg.refresh(),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(isRu ? 'Проверить снова' : 'Try Again'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        if (cfg.isMaintenanceTesterBypass) {
          return Column(
            children: [
              Material(
                color: Colors.amber.shade800,
                child: SafeArea(
                  bottom: false,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Text(
                      isRu
                          ? 'Техработы активны (режим тестера)'
                          : 'Maintenance Mode active (tester bypass)',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(child: child),
            ],
          );
        }

        return child;
      },
    );
  }
}
