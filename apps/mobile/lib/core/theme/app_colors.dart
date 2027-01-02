import 'package:flutter/material.dart';

/// Dark palette modelled on iOS system colours: black canvas, neutral grouped surfaces, one blue tint.
///
/// Surfaces are separated by tone rather than outlines. From back to front:
/// [background] < [surfaceContainer] < [surfaceHigh] < [surfaceHighest].
class AppColors {
  // Surfaces. Cards and sheets use [surfaceContainer]; fields and cells inside them use [surfaceHigh].
  static const Color background = Color(0xFF000000);
  static const Color surfaceCanvas = Color(0xFF000000);
  static const Color surfaceContainer = Color(0xFF1C1C1E);
  static const Color surfaceHigh = Color(0xFF2C2C2E);
  static const Color surfaceHighest = Color(0xFF3A3A3C);

  /// Translucent fill for bars that blur the content scrolling behind them.
  static const Color barFill = Color(0xD9121214);

  /// The raised thumb of a segmented control.
  static const Color segmentThumb = Color(0xFF636366);

  // Tint. [primary] is for text and icons, [primaryBrand] for fills behind white text.
  static const Color primary = Color(0xFF0A84FF);
  static const Color primaryBrand = Color(0xFF007AFF);
  static const Color primaryContainer = Color(0xFF0A3A6B);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryContainer = Color(0xFFD6E9FF);
  static const Color zerodhaBlue = Color(0xFF0A84FF);

  // Gains. [secondaryContainer] is a fill that takes dark text.
  static const Color secondary = Color(0xFF30D158);
  static const Color secondaryContainer = Color(0xFF30D158);
  static const Color onSecondary = Color(0xFF00260D);
  static const Color kiteGreen = Color(0xFF30D158);

  // Losses. [tertiaryContainer] is a fill that takes white text.
  static const Color tertiary = Color(0xFFFF453A);
  static const Color tertiaryContainer = Color(0xFFD70015);
  static const Color onTertiary = Color(0xFF3D0703);
  static const Color kiteRed = Color(0xFFFF453A);

  // Alerts
  static const Color error = Color(0xFFFF453A);
  static const Color errorContainer = Color(0xFF4A1512);
  static const Color onError = Color(0xFFFFE5E3);
  static const Color onErrorContainer = Color(0xFFFFE5E3);
  static const Color warning = Color(0xFFFF9F0A);

  // Text and hairlines
  static const Color onSurface = Color(0xFFFFFFFF);
  static const Color onSurfaceVariant = Color(0xFFC7C7CC);
  static const Color outline = Color(0xFF98989F);
  static const Color outlineVariant = Color(0xFF48484A);
  static const Color borderSubtle = Color(0xFF38383A);

  // Chart workspace
  static const Color tvDarkBg = Color(0xFF000000);
  static const Color tvCardBg = Color(0xFF1C1C1E);
  static const Color tvBorder = Color(0xFF38383A);

  // Skeletons
  static const Color shimmerBase = Color(0xFF2C2C2E);
  static const Color shimmerHighlight = Color(0xFF3A3A3C);
}
