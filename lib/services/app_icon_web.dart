import 'package:web/web.dart' as web;

/// Dynamically updates the active browser tab favicon and touch icon on Web
/// to match the chosen [squircleAssetPath].
void updateWebAppIcon(String squircleAssetPath) {
  try {
    final String normalizedPath = squircleAssetPath.startsWith('assets/')
        ? 'assets/$squircleAssetPath'
        : squircleAssetPath;
    final head = web.document.head;
    if (head == null) return;

    final links = head.querySelectorAll('link[rel*="icon"]');
    for (int i = 0; i < links.length; i++) {
      final node = links.item(i);
      if (node != null && node.nodeName.toLowerCase() == 'link') {
        (node as web.HTMLLinkElement).href = normalizedPath;
      }
    }

    final appleLinks = head.querySelectorAll('link[rel="apple-touch-icon"]');
    for (int i = 0; i < appleLinks.length; i++) {
      final node = appleLinks.item(i);
      if (node != null && node.nodeName.toLowerCase() == 'link') {
        (node as web.HTMLLinkElement).href = normalizedPath;
      }
    }
  } catch (_) {}
}
