import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// The colour pairs of the design: a soft background with a readable foreground (both checked
/// in theme_test.dart). Widgets take a [Tone] instead of raw colours.
enum Tone {
  teal(AppColors.tealDark, AppColors.mist, AppColors.teal),
  peach(AppColors.peachText, AppColors.peachSoft, Color(0xFFC2604A)),
  alert(AppColors.alert, AppColors.alertSoft, AppColors.alert),
  warn(AppColors.warn, AppColors.warnSoft, AppColors.warn),
  success(AppColors.success, AppColors.successSoft, AppColors.success),
  grey(AppColors.ink, AppColors.neutralSoft, AppColors.muted);

  const Tone(this.foreground, this.background, this.icon);

  /// Text on [background].
  final Color foreground;
  final Color background;

  /// Icons on [background] (icons need 3:1, so they may be a little lighter than text).
  final Color icon;
}
