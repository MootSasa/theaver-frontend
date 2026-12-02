import 'package:web/web.dart' as web;

int _webIconUpdateSeq = 0;

/// Dynamically updates the active browser tab favicon and touch icon on Web
/// to match the chosen [squircleAssetPath], replacing `<link>` elements with a
/// cache-busting token so Chromium/WebKit/Gecko repaint the tab icon at once.
void updateWebAppIcon(String squircleAssetPath) {
  try {
    final String basePath = squircleAssetPath.startsWith('assets/')
        ? 'assets/$squircleAssetPath'
        : squircleAssetPath;
    _webIconUpdateSeq++;
    final String bustedHref = '$basePath?v=$_webIconUpdateSeq';
    final head = web.document.head;
    if (head == null) return;

    void replaceLinks(String selector, String rel, {String? type}) {
      final existing = head.querySelectorAll(selector);
      final toRemove = <web.Node>[];
      for (int i = 0; i < existing.length; i++) {
        final node = existing.item(i);
        if (node != null) toRemove.add(node);
      }
      for (final node in toRemove) {
        node.parentNode?.removeChild(node);
      }
      final link = web.document.createElement('link') as web.HTMLLinkElement
        ..rel = rel
        ..href = bustedHref;
      if (type != null) {
        link.type = type;
      }
      head.appendChild(link);
    }

    replaceLinks('link[rel="icon"], link[rel="shortcut icon"]', 'icon',
        type: 'image/png');
    replaceLinks('link[rel="apple-touch-icon"]', 'apple-touch-icon');
  } catch (_) {}
}
