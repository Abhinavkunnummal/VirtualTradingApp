import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

final NumberFormat _indianDigits = NumberFormat('#,##,##0.00', 'en_IN');

/// Formats rupees with Indian digit grouping, e.g. ₹12,48,750.00.
String formatRupees(double value, {bool signed = false}) {
  final sign = value < 0 ? '-' : (signed ? '+' : '');
  return '$sign₹${_indianDigits.format(value.abs())}';
}

/// The violet card that holds the one number a screen is about.
class HeroCard extends StatelessWidget {
  final Widget child;

  const HeroCard({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: CustomPaint(
        painter: const _HeroBackdropPainter(),
        child: SizedBox(
          width: double.infinity,
          child: Padding(padding: const EdgeInsets.all(20), child: child),
        ),
      ),
    );
  }
}

/// Brand backdrop: oversized candle shapes, cropped by the card edge.
class _HeroBackdropPainter extends CustomPainter {
  const _HeroBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.primaryContainer);

    final shape = Paint()..color = Colors.white.withOpacity(0.06);
    const candleWidth = 34.0;
    // Left edge from the right, top and height as fractions of the card
    const candles = <List<double>>[
      [214, 0.62, 0.60],
      [162, 0.40, 0.50],
      [110, 0.52, 0.34],
      [58, 0.10, 0.56],
    ];
    for (final c in candles) {
      final left = size.width - c[0];
      final top = size.height * c[1];
      final height = size.height * c[2];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, candleWidth, height),
          const Radius.circular(10),
        ),
        shape,
      );
      canvas.drawRect(Rect.fromLTWH(left + candleWidth / 2 - 2, top - 26, 4, 26), shape);
      canvas.drawRect(Rect.fromLTWH(left + candleWidth / 2 - 2, top + height, 4, 26), shape);
    }
  }

  @override
  bool shouldRepaint(covariant _HeroBackdropPainter oldDelegate) => false;
}

/// Gain or loss chip for use on a [HeroCard].
class HeroChangePill extends StatelessWidget {
  final double value;
  final String text;

  const HeroChangePill({super.key, required this.value, required this.text});

  @override
  Widget build(BuildContext context) {
    final isGain = value >= 0;
    final color = isGain ? AppColors.gainOnBrand : AppColors.lossOnBrand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.28),
        borderRadius: BorderRadius.circular(20),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(isGain ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 14, color: color),
            const SizedBox(width: 4),
            Text(text, style: AppTypography.numericTable.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}

/// Label above a figure, sized to its column.
class HeroMetric extends StatelessWidget {
  final String label;
  final String value;

  const HeroMetric({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.labelSm.copyWith(color: AppColors.onPrimaryContainer),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: AppTypography.numericTable.copyWith(color: Colors.white, fontSize: 14)),
        ),
      ],
    );
  }
}

/// Round badge with the first letters of a ticker, tinted per symbol so rows are easy to scan.
class SymbolAvatar extends StatelessWidget {
  final String symbol;
  final double size;

  const SymbolAvatar({super.key, required this.symbol, this.size = 40});

  static const List<Color> _tints = [
    Color(0xFFA79BFF),
    Color(0xFF6FC3FF),
    Color(0xFFFFB27A),
    Color(0xFFF29BE0),
    Color(0xFF7FE0D4),
    Color(0xFFE8D37A),
  ];

  @override
  Widget build(BuildContext context) {
    final letters = symbol.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
    final tint = _tints[symbol.codeUnits.fold<int>(0, (sum, c) => sum + c) % _tints.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withOpacity(0.16),
        borderRadius: BorderRadius.circular(size * 0.34),
      ),
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(text: letters.length > 2 ? letters.substring(0, 2) : letters),
          textScaler: TextScaler.noScaling,
          style: AppTypography.labelMd.copyWith(color: tint, fontSize: size * 0.34, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}

/// Section title with an optional action on the right.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  const SectionHeader({super.key, required this.title, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: AppTypography.headlineSm.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (actionLabel != null) ...[
          const SizedBox(width: 8),
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                actionLabel!,
                style: AppTypography.labelMd.copyWith(color: AppColors.primary, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Segmented tab bar used by every tabbed screen.
class PillTabBar extends StatelessWidget implements PreferredSizeWidget {
  final TabController controller;
  final List<String> labels;

  const PillTabBar({super.key, required this.controller, required this.labels});

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: TabBar(
          controller: controller,
          indicator: BoxDecoration(
            color: AppColors.primaryBrand,
            borderRadius: BorderRadius.circular(12),
          ),
          indicatorSize: TabBarIndicatorSize.tab,
          dividerColor: Colors.transparent,
          splashBorderRadius: BorderRadius.circular(12),
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          labelColor: AppColors.onPrimary,
          unselectedLabelColor: AppColors.onSurfaceVariant,
          labelStyle: AppTypography.labelMd.copyWith(fontWeight: FontWeight.w700),
          unselectedLabelStyle: AppTypography.labelMd,
          tabs: [
            for (final label in labels) Tab(height: 36, child: FittedBox(fit: BoxFit.scaleDown, child: Text(label))),
          ],
        ),
      ),
    );
  }
}
