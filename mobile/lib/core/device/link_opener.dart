import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a link in another app: the dialer (tel:), the maps app (directions) or the browser.
/// Behind an interface so tests never leave the app.
abstract class LinkOpener {
  /// False when no app on the phone can open it.
  Future<bool> open(Uri uri);
}

/// url_launcher (BSD licence, from the Flutter team).
class PluginLinkOpener implements LinkOpener {
  const PluginLinkOpener();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      return false; // e.g. no dialer on a tablet
    }
  }
}

final linkOpenerProvider = Provider<LinkOpener>(
  (ref) => const PluginLinkOpener(),
);
