import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../l10n/app_localizations.dart';
import '../services/on_device_stt_model_manager.dart';
import '../services/on_device_stt_models.dart';
import '../utils/haptic_utils.dart';
import 'design_system/theav_design_system.dart';

/// Searchable Telegram-style bottom sheet listing all 29 on-device `tinyasr`
/// language packs (~30 MB each) with 1-tap download, live progress + cancel,
/// per-pack removal, and total disk usage summary.
class OnDeviceSttPacksSheet extends StatefulWidget {
  final OnDeviceSttModelManager? modelManager;

  const OnDeviceSttPacksSheet({super.key, this.modelManager});

  static Future<void> show(
    BuildContext context, {
    OnDeviceSttModelManager? modelManager,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => OnDeviceSttPacksSheet(modelManager: modelManager),
    );
  }

  @override
  State<OnDeviceSttPacksSheet> createState() => _OnDeviceSttPacksSheetState();
}

class _OnDeviceSttPacksSheetState extends State<OnDeviceSttPacksSheet> {
  late final OnDeviceSttModelManager _manager =
      widget.modelManager ?? OnDeviceSttModelManager.instance;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onManagerChanged);
    unawaited(_manager.init(refreshCatalogFromServer: true));
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  List<OnDeviceSttAsset> _filteredPacks(String localeCode) {
    final all = List<OnDeviceSttAsset>.from(_manager.catalog.languagePacks);
    final installedIds = _manager.installedPackIds;
    final q = _query.trim().toLowerCase();

    final filtered = q.isEmpty
        ? all
        : all.where((p) {
            if (p.id.toLowerCase().contains(q)) return true;
            if (p.nameRu.toLowerCase().contains(q)) return true;
            if (p.nameEn.toLowerCase().contains(q)) return true;
            for (final code in p.languages) {
              if (code.toLowerCase() == q || code.toLowerCase().startsWith(q)) {
                return true;
              }
            }
            return false;
          }).toList();

    filtered.sort((a, b) {
      final aInst = installedIds.contains(a.id) ? 0 : 1;
      final bInst = installedIds.contains(b.id) ? 0 : 1;
      if (aInst != bInst) return aInst.compareTo(bInst);
      final aRec = a.recommended ? 0 : 1;
      final bRec = b.recommended ? 0 : 1;
      if (aRec != bRec) return aRec.compareTo(bRec);
      return a.displayName(localeCode).compareTo(b.displayName(localeCode));
    });
    return filtered;
  }

  Future<void> _confirmDeleteAll(BuildContext context) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          l10n.trOr('voice_audio_stt_delete_all_title', 'Удалить все модели?'),
        ),
        content: Text(
          l10n.trOr(
            'voice_audio_stt_delete_all_body',
            'Все скачанные языковые пакеты и базовые модели распознавания будут удалены с устройства. Их можно скачать снова в любой момент.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.trOr('cancel', 'Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.trOr('delete', 'Удалить')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      HapticUtils.tap();
      await _manager.deleteAllModels();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final palette = context.theav;
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).languageCode;
    final packs = _filteredPacks(locale);
    final totalBytes = _manager.totalInstalledBytes;
    final installedCount = _manager.installedPackIds.length;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHigh,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.trOr(
                                'voice_audio_stt_packs_sheet_title',
                                'Языковые пакеты',
                              ),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              totalBytes > 0
                                  ? l10n.trOr(
                                      'voice_audio_stt_packs_storage_summary',
                                      'Установлено: $installedCount · ${formatSttBytes(totalBytes)}',
                                    )
                                      .replaceAll('{count}', '$installedCount')
                                      .replaceAll(
                                        '{size}',
                                        formatSttBytes(totalBytes),
                                      )
                                  : l10n.trOr(
                                      'voice_audio_stt_packs_empty_summary',
                                      'Все модели работают локально (~30 МБ на пакет)',
                                    ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: palette.subtext,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (totalBytes > 0)
                        IconButton(
                          key: const ValueKey('stt_packs_delete_all_btn'),
                          tooltip: l10n.trOr(
                            'voice_audio_stt_delete_all_title',
                            'Удалить все модели',
                          ),
                          onPressed: () => _confirmDeleteAll(context),
                          icon: iconoir.Trash(
                            width: 20,
                            height: 20,
                            color: colorScheme.error,
                          ),
                        ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: iconoir.Xmark(
                          width: 20,
                          height: 20,
                          color: palette.subtext,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: TextField(
                    key: const ValueKey('stt_packs_search_field'),
                    controller: _searchController,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.trOr(
                        'voice_audio_stt_packs_search_hint',
                        'Поиск языка (например, русский, немецкий, en)…',
                      ),
                      prefixIcon: Padding(
                        padding: const EdgeInsets.all(12),
                        child: iconoir.Search(
                          width: 18,
                          height: 18,
                          color: palette.subtext,
                        ),
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                              icon: iconoir.Xmark(
                                width: 16,
                                height: 16,
                                color: palette.subtext,
                              ),
                            )
                          : null,
                      filled: true,
                      fillColor:
                          colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: packs.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              l10n.trOr(
                                'voice_audio_stt_packs_no_results',
                                'Языки не найдены',
                              ),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: palette.subtext,
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          itemCount: packs.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 1,
                            color: colorScheme.outlineVariant
                                .withValues(alpha: 0.25),
                          ),
                          itemBuilder: (context, index) {
                            final pack = packs[index];
                            return _LanguagePackTile(
                              key: ValueKey('stt_pack_row_${pack.id}'),
                              pack: pack,
                              manager: _manager,
                              localeCode: locale,
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LanguagePackTile extends StatelessWidget {
  final OnDeviceSttAsset pack;
  final OnDeviceSttModelManager manager;
  final String localeCode;

  const _LanguagePackTile({
    super.key,
    required this.pack,
    required this.manager,
    required this.localeCode,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final palette = context.theav;
    final l10n = context.l10n;

    final installed = manager.isPackInstalled(pack.id);
    final downloading = manager.isPackDownloading(pack.id);
    final progress = manager.downloadProgressFor(pack.id) ?? 0.0;
    final error = manager.lastErrorFor(pack.id);
    final installedBytes = manager.installedBytesForPack(pack.id);
    final sizeLabel = formatSttBytes(
      installed && installedBytes > 0 ? installedBytes : pack.sizeBytes,
    );
    final codesLabel = pack.languages.map((c) => c.toUpperCase()).join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: (installed ? palette.primary : palette.subtext)
                  .withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Center(
              child: installed
                  ? iconoir.CheckCircle(
                      width: 20,
                      height: 20,
                      color: palette.primary,
                    )
                  : iconoir.Language(
                      width: 20,
                      height: 20,
                      color: palette.subtext,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pack.displayName(localeCode),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$codesLabel · $sizeLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.subtext,
                  ),
                ),
                if (downloading) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress > 0.01 ? progress : null,
                      minHeight: 4,
                    ),
                  ),
                ] else if (error != null && error.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    l10n.trOr(
                      'voice_audio_stt_pack_download_failed',
                      'Ошибка загрузки — нажмите, чтобы повторить',
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (downloading)
            IconButton(
              tooltip: l10n.trOr('cancel', 'Отмена'),
              onPressed: () {
                HapticUtils.tap();
                unawaited(manager.cancelDownload(pack.id));
              },
              icon: iconoir.Xmark(
                width: 20,
                height: 20,
                color: palette.subtext,
              ),
            )
          else if (installed)
            IconButton(
              key: ValueKey('stt_pack_delete_${pack.id}'),
              tooltip: l10n.trOr('delete', 'Удалить'),
              onPressed: () {
                HapticUtils.tap();
                unawaited(manager.deletePack(pack.id));
              },
              icon: iconoir.Trash(
                width: 19,
                height: 19,
                color: colorScheme.error.withValues(alpha: 0.85),
              ),
            )
          else
            FilledButton.tonal(
              key: ValueKey('stt_pack_download_${pack.id}'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              onPressed: () {
                HapticUtils.tap();
                unawaited(manager.downloadPack(pack.id));
              },
              child: iconoir.Download(
                width: 18,
                height: 18,
                color: colorScheme.onSecondaryContainer,
              ),
            ),
        ],
      ),
    );
  }
}
