import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// Hands a file to another app through Android's share sheet (e.g. the calendar's .ics file to
/// Google Calendar, Samsung Calendar, Gmail or Files). An interface, so tests never open a sheet.
abstract class FileSharer {
  /// true = the user picked an app, false = the sheet was closed. Android does not always tell,
  /// so "unknown" counts as shared. Throws when the phone cannot share at all.
  Future<bool> shareText({
    required String text,
    required String fileName,
    required String mimeType,
    required String subject,
  });
}

/// The real one: the share_plus plugin (it writes the file in the app's cache and gives the other
/// app read access to that one file only).
class PluginFileSharer implements FileSharer {
  @override
  Future<bool> shareText({
    required String text,
    required String fileName,
    required String mimeType,
    required String subject,
  }) async {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(utf8.encode(text), mimeType: mimeType)],
        fileNameOverrides: [fileName],
        subject: subject,
      ),
    );
    return result.status != ShareResultStatus.dismissed;
  }
}

final fileSharerProvider = Provider<FileSharer>((ref) => PluginFileSharer());
