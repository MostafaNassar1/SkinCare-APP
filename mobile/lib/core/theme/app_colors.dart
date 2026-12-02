import 'package:flutter/material.dart';

/// The colours of the approved design (Phase 4 Step 2 deck, slide 4). Change them here only.
abstract final class AppColors {
  /// Buttons, selected items, links. 5.8:1 on white.
  static const teal = Color(0xFF2F6F6A);
  static const tealDark = Color(0xFF1F4F4B);

  /// Selected backgrounds and information cards ("teal mist").
  static const mist = Color(0xFFE1EFEC);

  /// Celebration, Top pick, streak. Decoration ONLY: 2.4:1 on white, too light for text.
  static const peach = Color(0xFFE8927C);
  static const peachSoft = Color(0xFFFCEDE8);

  /// Text on a peach background (Top pick label): 5.3:1 on [peachSoft].
  static const peachText = Color(0xFFA2462F);

  /// Main text. 14.7:1 on white.
  static const ink = Color(0xFF1C2B29);

  /// Secondary text. 5.4:1 on white.
  static const muted = Color(0xFF5E6E6B);

  /// Borders and dividers (not text).
  static const line = Color(0xFFDDE5E3);

  /// App background ("cloud"); cards are white on it.
  static const background = Color(0xFFF6F8F7);
  static const surface = Color(0xFFFFFFFF);

  /// Dermatologist and safety ONLY, so red never loses its meaning. 5.7:1 on white.
  static const alert = Color(0xFFB3412F);
  static const alertSoft = Color(0xFFFBE9E5);

  // darker than the deck's #2E7D5B, which was only 4.3:1 on successSoft (found by theme_test)
  static const success = Color(0xFF276B4E);
  static const successSoft = Color(0xFFE3F2EA);

  /// A choice that stays the user's, with a warning (own product with an allergen).
  // darker than the deck's #9A6212 (exactly 4.5:1 on warnSoft: no margin)
  static const warn = Color(0xFF8A570F);
  static const warnSoft = Color(0xFFFBF0DC);

  /// Neutral greys for switches, empty dots and disabled buttons (not text).
  static const neutral = Color(0xFFC9D3D1);
  static const neutralSoft = Color(0xFFEEF2F1);
  static const disabledText = Color(0xFF8A9996);
}
