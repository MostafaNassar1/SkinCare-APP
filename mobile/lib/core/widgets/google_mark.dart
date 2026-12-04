import 'package:flutter/material.dart';

/// A plain "G" until Step 5 adds Google sign-in (with Google's own button rules).
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key});

  @override
  Widget build(BuildContext context) {
    // decoration: the button's own text says "Continue with Google"
    return ExcludeSemantics(child: _mark());
  }

  Widget _mark() {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF3D6FD9), width: 2),
      ),
      child: const Text(
        'G',
        style: TextStyle(
          color: Color(0xFF3D6FD9),
          fontWeight: FontWeight.w800,
          fontSize: 12,
        ),
      ),
    );
  }
}
