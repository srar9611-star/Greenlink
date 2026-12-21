import 'dart:ui';
import 'package:flutter/material.dart';

class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.accent, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final Color? accent;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final glow = accent ?? const Color(0xFF6D8C9C);
    return ClipRRect(
      borderRadius: BorderRadius.circular(25),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .055),
            borderRadius: BorderRadius.circular(25),
            border: Border.all(color: glow.withValues(alpha: .28)),
            boxShadow: [BoxShadow(color: glow.withValues(alpha: .08), blurRadius: 28, spreadRadius: 1)],
          ),
          child: child,
        ),
      ),
    );
  }
}
