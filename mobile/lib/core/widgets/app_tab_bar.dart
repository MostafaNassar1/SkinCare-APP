import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// The bottom bar of the design (deck v2): Today · Calendar · Scan (raised centre button) · Map
/// · Profile.
///
/// The labels follow the phone's text size only up to [maxTextScale] and stay on one line
/// (shrunk to fit a narrow phone): at 200 % "Calendar" broke onto two lines, overflowed the
/// bar and "Scan" ran into the camera circle (found in the real run of Phase 4 Step 9.2). The bar
/// keeps its height, as Android's own bars do; screen readers still read every full name.
class AppTabBar extends StatelessWidget {
  const AppTabBar({super.key, required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  /// The largest text size of the labels (1.3 = 130 %).
  static const maxTextScale = 1.3;

  static const _tabs = [
    (Icons.wb_sunny_outlined, Icons.wb_sunny_rounded, 'Today'),
    (Icons.calendar_month_outlined, Icons.calendar_month_rounded, 'Calendar'),
    (Icons.photo_camera_outlined, Icons.photo_camera_rounded, 'Scan'),
    (Icons.location_on_outlined, Icons.location_on_rounded, 'Map'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
  ];

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(context).textTheme.labelSmall!;
    return Material(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Container(
          height: 72,
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.line)),
          ),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: maxTextScale,
            child: Row(
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  Expanded(
                    child: i == 2 ? _scanButton(label, i) : _tab(label, i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(TextStyle label, int i) {
    final (icon, selectedIcon, text) = _tabs[i];
    final selected = i == currentIndex;
    final color = selected ? AppColors.tealDark : AppColors.muted;
    return Semantics(
      selected: selected,
      button: true,
      label: text,
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onTap(i),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 56,
              height: 30,
              decoration: BoxDecoration(
                color: selected ? AppColors.mist : Colors.transparent,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                selected ? selectedIcon : icon,
                color: color,
                size: 22,
              ),
            ),
            const SizedBox(height: 3),
            _label(text, label.copyWith(color: color)),
          ],
        ),
      ),
    );
  }

  Widget _scanButton(TextStyle label, int i) {
    final selected = i == currentIndex;
    return Semantics(
      selected: selected,
      button: true,
      label: 'Scan',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => onTap(i),
        behavior: HitTestBehavior.opaque,
        // the circle rises above the bar on purpose (design v2) without making the bar taller;
        // the Stack takes the bar's full height so the circle is placed against the bar's top
        child: SizedBox.expand(
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Positioned(
                top: -18,
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: AppColors.teal,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x592F6F6A),
                        blurRadius: 14,
                        offset: Offset(0, 5),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.photo_camera_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _label(
                  'Scan',
                  label.copyWith(
                    color: selected ? AppColors.tealDark : AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One line, made smaller rather than cut or wrapped when the tab is too narrow.
  Widget _label(String text, TextStyle style) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, style: style, maxLines: 1, softWrap: false),
    ),
  );
}
