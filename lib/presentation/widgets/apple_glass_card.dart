import 'package:flutter/material.dart';
import 'glass_container.dart';

/// Apple-style glass card — now a thin wrapper over [GlassContainer], which
/// owns the theme-aware glass look (the old procedural noise painter was
/// never drawn and has been removed).
class AppleGlassCard extends StatelessWidget {
  final double? width;
  final double? height;
  final double borderRadius;
  final Widget? child;
  final Color? glowColor;
  final double glowOpacity;
  final double blurSigma;
  final EdgeInsetsGeometry? padding;
  final Color? borderColor;

  const AppleGlassCard({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 20,
    this.child,
    this.glowColor,
    this.glowOpacity = 0.4,
    this.blurSigma = 20,
    this.padding,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      width: width,
      height: height,
      borderRadius: borderRadius,
      padding: padding,
      child: child ?? const SizedBox.shrink(),
    );
  }
}
