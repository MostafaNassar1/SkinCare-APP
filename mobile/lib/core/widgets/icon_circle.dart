import 'package:flutter/material.dart';

import 'tone.dart';

/// An icon in a soft circle, the repeated motif of the design (list rows, alerts, headers).
class IconCircle extends StatelessWidget {
  const IconCircle(
    this.icon, {
    super.key,
    this.tone = Tone.teal,
    this.size = 40,
  });

  final IconData icon;
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tone.background, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.52, color: tone.icon),
    );
  }
}
