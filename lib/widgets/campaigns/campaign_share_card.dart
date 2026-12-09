import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http_parser/http_parser.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:share_plus/share_plus.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/auth_service.dart';
import '../../services/chat_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/image_utils.dart';
import '../chat/forward_chat_picker_sheet.dart';
import '../design_system/theav_design_system.dart';
import 'campaign_editorial_tokens.dart';
import 'campaign_slide_views.dart';

/// Collectible summary poster card rendered in the user's active theme both on
/// slide 08 and exported cleanly to PNG via [RepaintBoundary] for chat/OS sharing.
class CampaignSharePosterCard extends StatelessWidget {
  final CampaignShareData data;
  final bool hideTopPeer;
  final CampaignEditorialPalette? palette;

  const CampaignSharePosterCard({
    super.key,
    required this.data,
    required this.hideTopPeer,
    this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette ?? CampaignEditorialPalette.fromContext(context);
    final avatarProvider = avatarImageProvider(data.avatarUrl);
    final initial = data.displayName.trim().isNotEmpty
        ? data.displayName.trim()[0].toUpperCase()
        : '?';
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final int statMaxLines = textScale > 1.25 ? 2 : 1;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: p.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.hairline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top folio line with active app icon emblem
          Row(
            children: [
              const CampaignAppIconEmblem(size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'THEAVER · ${data.year}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: p.folioStyle(context),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: p.accent, width: 1),
                ),
                child: Text(
                  '${data.year}',
                  style: p.folioStyle(context).copyWith(
                        color: p.accent,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(height: 1, color: p.hairline),
          const SizedBox(height: 14),

          // Identity row
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: p.surface,
                backgroundImage: avatarProvider,
                child: avatarProvider == null
                    ? ExcludeSemantics(
                        child: Text(
                          initial,
                          style: p.tabularValueStyle(
                            context,
                            size: 16,
                            color: p.textPrimary,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: p.tabularValueStyle(context, size: 15.5),
                    ),
                    if (data.username.isNotEmpty)
                      Text(
                        '@${data.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: p.bodyStyle(
                          context,
                          size: 12.5,
                          color: p.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Archetype headline
          Semantics(
            header: true,
            child: Text(
              data.archetypeTitle,
              style: p.titleStyle(context, size: 22),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            data.archetypeDesc,
            style: p.bodyStyle(context, size: 13.5),
          ),
          const SizedBox(height: 16),
          Container(height: 1, color: p.hairline),
          const SizedBox(height: 12),

          // Key stats row (tabular figures)
          if (data.stats.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < data.stats.length; i++) ...[
                  if (i > 0)
                    Container(
                      width: 1,
                      height: 32,
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      color: p.hairline,
                    ),
                  Expanded(
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data.stats[i].value,
                            maxLines: statMaxLines,
                            overflow: TextOverflow.ellipsis,
                            style: p.tabularValueStyle(context, size: 16),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            data.stats[i].label,
                            maxLines: statMaxLines,
                            overflow: TextOverflow.ellipsis,
                            style: p.bodyStyle(
                              context,
                              size: 11.5,
                              color: p.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),

          if (!hideTopPeer && data.topPeerName.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(height: 1, color: p.hairline),
            const SizedBox(height: 10),
            MergeSemantics(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      data.topPeerLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: p.bodyStyle(
                        context,
                        size: 12.5,
                        color: p.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      data.topPeerName,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: p.tabularValueStyle(context, size: 13.5),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (data.footerTag.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              data.footerTag,
              style: p.folioStyle(context),
            ),
          ],
        ],
      ),
    );
  }
}

/// Helper for capturing a [RepaintBoundary] to PNG bytes and sharing to a Theaver chat or OS share sheet.
class CampaignShareExporter {
  static Future<Uint8List?> captureBoundaryToPng(
    GlobalKey boundaryKey, {
    double pixelRatio = 3.0,
  }) async {
    try {
      final ctx = boundaryKey.currentContext;
      if (ctx == null) return null;
      final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return byteData?.buffer.asUint8List();
    } catch (e) {
      debugPrint('[CampaignShareExporter] captureBoundaryToPng error: $e');
      return null;
    }
  }

  /// Presents a clean choice sheet: send PNG directly to a Theaver chat or share externally.
  static Future<bool> showShareOptions(
    BuildContext context, {
    required GlobalKey boundaryKey,
    required CampaignShareData data,
    VoidCallback? onShared,
  }) async {
    final l10n = context.l10n;
    final choice = await showTheavModalSheet<String>(
      context: context,
      title: l10n.trOr('campaigns_share_title', 'Поделиться карточкой'),
      showCloseButton: true,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (sheetCtx) {
        final palette = sheetCtx.theav;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ShareOptionTile(
              icon: iconoir.SendDiagonal(width: 18, height: 18, color: palette.onSurface),
              title: l10n.trOr('campaigns_share_to_chat', 'Отправить в чат Theaver'),
              subtitle: l10n.trOr(
                'campaigns_share_to_chat_sub',
                'Выбрать собеседника, группу или Избранное',
              ),
              onTap: () => Navigator.of(sheetCtx).pop('chat'),
            ),
            const SizedBox(height: 8),
            _ShareOptionTile(
              icon: iconoir.ShareIos(width: 18, height: 18, color: palette.onSurface),
              title: l10n.trOr('campaigns_share_external', 'Поделиться через систему'),
              subtitle: l10n.trOr(
                'campaigns_share_external_sub',
                'Сохранить PNG или отправить в другое приложение',
              ),
              onTap: () => Navigator.of(sheetCtx).pop('external'),
            ),
          ],
        );
      },
    );

    if (choice == null || !context.mounted) return false;
    final pngBytes = await captureBoundaryToPng(boundaryKey);
    if (pngBytes == null || pngBytes.isEmpty) {
      if (context.mounted) {
        GlassToastService().show(
          context,
          l10n.trOr('campaigns_share_failed', 'Не удалось подготовить картинку'),
        );
      }
      return false;
    }

    if (choice == 'chat') {
      if (!context.mounted) return false;
      final targetChat = await ForwardChatPickerSheet.pickTargetChat(
        context,
        fromChatId: '',
        messageCount: 1,
      );
      if (targetChat == null || !context.mounted) return false;
      GlassToastService().show(
        context,
        l10n.trOr('campaigns_uploading_share', 'Отправляем карточку...'),
      );
      final ok = await _uploadAndSendToChat(
        targetChatId: targetChat.chatId,
        pngBytes: pngBytes,
        fileName: 'theaver_recap_${data.year}.png',
        caption: '${data.archetypeTitle} — ${data.footerTag}',
      );
      if (context.mounted) {
        GlassToastService().show(
          context,
          ok
              ? l10n.trOr('campaigns_share_sent', 'Карточка отправлена в чат')
              : l10n.trOr('campaigns_share_failed', 'Не удалось отправить карточку'),
        );
      }
      if (ok) onShared?.call();
      return ok;
    }

    try {
      final xFile = XFile.fromData(
        pngBytes,
        mimeType: 'image/png',
        name: 'theaver_recap_${data.year}.png',
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [xFile],
          text: kIsWeb ? null : '${data.archetypeTitle} · ${data.footerTag}',
        ),
      );
      onShared?.call();
      return true;
    } catch (e) {
      debugPrint('[CampaignShareExporter] external share error: $e');
      if (context.mounted) {
        GlassToastService().show(
          context,
          l10n.trOr('campaigns_share_failed', 'Не удалось поделиться карточкой'),
        );
      }
      return false;
    }
  }

  static Future<bool> _uploadAndSendToChat({
    required String targetChatId,
    required Uint8List pngBytes,
    required String fileName,
    required String caption,
  }) async {
    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return false;

      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
      ));
      final formData = FormData.fromMap({
        'file': MultipartFile.fromBytes(
          pngBytes,
          filename: fileName,
          contentType: MediaType('image', 'png'),
        ),
      });
      final uploadResp = await dio.post(
        '${AppConfig.baseUrl}/api/files/upload',
        data: formData,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final respData = uploadResp.data;
      if (respData is! Map || respData['success'] != true) return false;
      final fileObj = respData['file'];
      final fileUrl = (fileObj is Map ? fileObj['url'] : respData['url'])?.toString() ?? '';
      if (fileUrl.isEmpty) return false;

      final sendRes = await ChatService.sendMessage(
        chatId: targetChatId,
        content: caption,
        messageType: 'image',
        fileUrl: fileUrl,
        fileName: fileName,
      );
      return sendRes['success'] == true;
    } catch (e) {
      debugPrint('[CampaignShareExporter] _uploadAndSendToChat error: $e');
      return false;
    }
  }
}

class _ShareOptionTile extends StatelessWidget {
  final Widget icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ShareOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final surface = TheavSurfaceStyle.of(context);
    final palette = surface.palette;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          color: surface.cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: surface.hairlineBorder, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: SizedBox(width: 24, height: 24, child: Center(child: icon)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: palette.onSurface,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: palette.subtext,
                                ),
                          ),
                        ],
                      ),
                    ),
                    ExcludeSemantics(
                      child: iconoir.NavArrowRight(
                        width: 16,
                        height: 16,
                        color: palette.subtext,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
