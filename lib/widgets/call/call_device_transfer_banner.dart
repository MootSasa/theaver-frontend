import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../services/call_state_provider.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/liquid_glass_provider.dart';
import 'call_banner_style.dart';

/// Compact banner shown when an active call is running on another device of the
/// same account, allowing one-tap seamless transfer to this device.
///
/// Shares the calm Telegram + Liquid Glass call palette from [CallBannerPalette].
class CallDeviceTransferBanner extends StatelessWidget {
  const CallDeviceTransferBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final activeCallId = callProvider.otherDeviceActiveCallId;

    if (activeCallId == null ||
        activeCallId.isEmpty ||
        callProvider.hasActiveCall) {
      return const SizedBox.shrink();
    }

    final isEn = (AppLocalizations.of(context)?.locale.languageCode ?? 'ru')
        .toLowerCase()
        .startsWith('en');
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassProvider = Provider.of<LiquidGlassProvider?>(context);
    final useGlass = glassProvider?.enabled ?? false;
    final isFullGlass = glassProvider?.isFull ?? false;
    final tone = CallBannerPalette.resolve(
      isDark: isDark,
      useGlass: useGlass,
    );

    final rawTitle = callProvider.otherDeviceActiveChatTitle ??
        (isEn ? 'Call' : 'Звонок');
    final otherChatId = callProvider.otherDeviceActiveChatId;

    return ValueListenableBuilder<int>(
      valueListenable: ContactsService.revisionNotifier,
      builder: (context, _, __) {
        String chatTitle = rawTitle;
        if (otherChatId != null && otherChatId.isNotEmpty) {
          final cachedChat = ChatInstantCache.instance.getSync(otherChatId)?.chat;
          if (cachedChat != null &&
              cachedChat.chatType == 'private' &&
              !cachedChat.isBot &&
              ContactsService.shouldResolveUserIdentity(
                cachedChat.otherUserId,
              )) {
            chatTitle = ContactsService.resolvePeerName(
              cachedChat.otherUserId,
              rawTitle,
              isBot: cachedChat.isBot,
            );
          }
        }

        final subtitle =
            isEn ? 'Active on another device' : 'Звонок на другом устройстве';
        final transferLabel = isEn ? 'Transfer' : 'Перевести';

        final content = Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Center(
                    child: Icon(
                      Icons.devices_rounded,
                      color: tone.foreground,
                      size: 17,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        chatTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tone.foreground,
                          fontWeight: FontWeight.w600,
                          fontSize: 13.0,
                          height: 1.15,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tone.secondaryForeground,
                          fontWeight: FontWeight.w500,
                          fontSize: 11.5,
                          height: 1.15,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  button: true,
                  label: transferLabel,
                  child: Material(
                    color: tone.controlFill,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () async {
                        HapticFeedback.lightImpact();
                        await callProvider.transferActiveCallFromBanner();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        child: Text(
                          transferLabel,
                          style: TextStyle(
                            color: tone.foreground,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.0,
                            height: 1.1,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: useGlass && glassProvider != null
              ? LiquidGlassLens(
                  style: glassProvider.createStyle(
                    context: context,
                    cornerRadius: CallBannerPalette.compactRadius,
                    color: tone.glassTint,
                    refractionIndex: isFullGlass ? 1.09 : 1.04,
                    refractionWidth: 18.0,
                  ),
                  touch: const LiquidGlassTouch.flexing(
                    LiquidGlassFlex(
                      stretch: 3,
                      squeeze: 0.78,
                      lean: 0.16,
                      grip: 0.45,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        CallBannerPalette.compactRadius,
                      ),
                      border: Border.all(color: tone.border, width: 0.6),
                    ),
                    child: content,
                  ),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: tone.background,
                    borderRadius: BorderRadius.circular(
                      CallBannerPalette.compactRadius,
                    ),
                    border: Border.all(color: tone.border, width: 0.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      CallBannerPalette.compactRadius,
                    ),
                    child: content,
                  ),
                ),
        );
      },
    );
  }
}
