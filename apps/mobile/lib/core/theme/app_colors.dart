import 'package:flutter/material.dart';

/// TradeVerse "Midnight" palette: indigo-black surfaces, violet brand, mint gains, coral losses.
///
/// Surfaces are separated by tone rather than outlines. From back to front:
/// [background] < [surfaceLowest] < [surfaceContainer] < [surfaceHigh] < [surfaceHighest].
class AppColors {
  // Surfaces
  static const Color background = Color(0xFF0B0A14);
  static const Color surfaceCanvas = Color(0xFF0B0A14);
  static const Color surfaceLowest = Color(0xFF110F1D);
  static const Color surfaceLow = Color(0xFF13111F);
  static const Color surfaceContainer = Color(0xFF181629);
  static const Color surfaceHigh = Color(0xFF221F38);
  static const Color surfaceHighest = Color(0xFF2C2847);

  // Brand. [primary] is for text and icons, [primaryBrand] for fills behind white text.
  static const Color primary = Color(0xFFA79BFF);
  static const Color primaryBrand = Color(0xFF6D5CF0);
  static const Color primaryContainer = Color(0xFF4433B5);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color onPrimaryContainer = Color(0xFFE6E1FF);
  static const Color zerodhaBlue = Color(0xFF7C6BFF);

  // Gains. [secondaryContainer] is a fill that takes dark text.
  static const Color secondary = Color(0xFF2FD6A0);
  static const Color secondaryContainer = Color(0xFF2FD6A0);
  static const Color onSecondary = Color(0xFF04291D);
  static const Color kiteGreen = Color(0xFF2FD6A0);

  // Losses. [tertiaryContainer] is a fill that takes white text.
  static const Color tertiary = Color(0xFFFF6B7A);
  static const Color tertiaryContainer = Color(0xFFD63C52);
  static const Color onTertiary = Color(0xFF3D0710);
  static const Color kiteRed = Color(0xFFFF6B7A);

  // Gains and losses on the violet hero card, where the regular tones lack contrast
  static const Color gainOnBrand = Color(0xFF8CF7D0);
  static const Color lossOnBrand = Color(0xFFFFC2C9);

  // Alerts
  static const Color error = Color(0xFFFF6B7A);
  static const Color errorContainer = Color(0xFF5A1826);
  static const Color onError = Color(0xFFFFE1E5);
  static const Color onErrorContainer = Color(0xFFFFE1E5);
  static const Color warning = Color(0xFFFFC266);

  // Text and hairlines
  static const Color onSurface = Color(0xFFF3F1FF);
  static const Color onSurfaceVariant = Color(0xFFC4BFDD);
  static const Color outline = Color(0xFF9691B3);
  static const Color outlineVariant = Color(0xFF3B3658);
  static const Color borderSubtle = Color(0xFF262339);

  // Chart workspace
  static const Color tvDarkBg = Color(0xFF0B0A14);
  static const Color tvCardBg = Color(0xFF13111F);
  static const Color tvBorder = Color(0xFF262339);

  // Skeletons
  static const Color shimmerBase = Color(0xFF1D1A30);
  static const Color shimmerHighlight = Color(0xFF2C2847);
}
