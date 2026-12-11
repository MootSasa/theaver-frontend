import 'dart:async' show unawaited;

import 'package:flutter/material.dart';

import '../../models/theav_media_item.dart';
import '../../services/screen_protection_service.dart';
import '../media_viewer/theav_media_viewer.dart';
import '../media_viewer/theav_media_viewer_route.dart';

/// Fullscreen photo viewer powered by [TheavMediaViewer].
class FullscreenPhotoViewer extends StatefulWidget {
  final String url;
  final String? tag;
  final String? localFilePath;
  final bool hasProtectedContent;

  const FullscreenPhotoViewer({
    super.key,
    required this.url,
    this.tag,
    this.localFilePath,
    this.hasProtectedContent = false,
  });

  static Future<void> open(
    BuildContext context,
    String url, {
    String? tag,
    String? localFilePath,
    bool hasProtectedContent = false,
  }) {
    if (url.isEmpty) return Future<void>.value();
    return Navigator.of(context, rootNavigator: true).push<void>(
      TheavMediaViewerRoute<void>(
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: Navigator.of(context, rootNavigator: true).context,
        ),
        builder: (_) => FullscreenPhotoViewer(
          url: url,
          tag: tag,
          localFilePath: localFilePath,
          hasProtectedContent: hasProtectedContent,
        ),
      ),
    );
  }

  @override
  State<FullscreenPhotoViewer> createState() => _FullscreenPhotoViewerState();
}

class _FullscreenPhotoViewerState extends State<FullscreenPhotoViewer> {
  late final String _screenProtectionKey =
      'fullscreen_photo_${identityHashCode(this)}';

  @override
  void initState() {
    super.initState();
    unawaited(
      ScreenProtectionService.instance.sync(
        _screenProtectionKey,
        widget.hasProtectedContent,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant FullscreenPhotoViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasProtectedContent != widget.hasProtectedContent) {
      unawaited(
        ScreenProtectionService.instance.sync(
          _screenProtectionKey,
          widget.hasProtectedContent,
        ),
      );
    }
  }

  @override
  void dispose() {
    unawaited(ScreenProtectionService.instance.release(_screenProtectionKey));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = TheavMediaItem(
      id: 'photo_${widget.tag ?? widget.url}',
      kind: TheavMediaKind.photo,
      url: widget.url,
      localFilePath: widget.localFilePath,
      heroTag: widget.tag ?? 'photo_${widget.url}',
      hasProtectedContent: widget.hasProtectedContent,
    );
    return TheavMediaViewer(
      items: <TheavMediaItem>[item],
      initialIndex: 0,
    );
  }
}
