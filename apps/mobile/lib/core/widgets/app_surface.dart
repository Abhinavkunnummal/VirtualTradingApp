import 'package:flutter/cupertino.dart';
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

/// Large left-aligned title for the root screen of a tab.
class LargeTitle extends StatelessWidget {
  static const double toolbarHeight = 60;

  final String text;

  const LargeTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(text, style: AppTypography.displayLg),
    );
  }
}

/// Rounded container for a block of related content.
class GroupedCard extends StatelessWidget {
  static const double radius = 16;

  final Widget child;
  final EdgeInsetsGeometry padding;

  const GroupedCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceContainer,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// One row of an inset grouped list. Rows join into a single card, including in lazily built lists:
/// the first and last round their outer corners and the rest are split by a hairline.
class GroupedRow extends StatelessWidget {
  final int index;
  final int count;
  final Widget child;
  final Color color;

  /// Where the hairline starts, so that it lines up with the row's text.
  final double separatorIndent;

  const GroupedRow({
    super.key,
    required this.index,
    required this.count,
    required this.child,
    this.color = AppColors.surfaceContainer,
    this.separatorIndent = 16,
  });

  @override
  Widget build(BuildContext context) {
    const corner = Radius.circular(GroupedCard.radius);
    final isLast = index == count - 1;
    return Material(
      color: color,
      clipBehavior: index == 0 || isLast ? Clip.antiAlias : Clip.none,
      borderRadius: BorderRadius.vertical(
        top: index == 0 ? corner : Radius.zero,
        bottom: isLast ? corner : Radius.zero,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          child,
          if (!isLast) Divider(indent: separatorIndent),
        ],
      ),
    );
  }
}

/// Tappable settings-style row: icon, label and a chevron.
class LinkRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool showChevron;

  const LinkRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = AppColors.onSurface,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 22, color: color == AppColors.onSurface ? AppColors.primary : color),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: AppTypography.bodyLg.copyWith(color: color),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (showChevron) const Icon(CupertinoIcons.chevron_right, size: 16, color: AppColors.outline),
          ],
        ),
      ),
    );
  }
}

/// Gain or loss with a direction arrow, so the meaning does not rest on colour alone.
class ChangeLabel extends StatelessWidget {
  final double value;
  final String text;

  const ChangeLabel({super.key, required this.value, required this.text});

  @override
  Widget build(BuildContext context) {
    final isGain = value >= 0;
    final color = isGain ? AppColors.secondary : AppColors.tertiary;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isGain ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 16, color: color),
          const SizedBox(width: 4),
          Text(text, style: AppTypography.numericTable.copyWith(color: color, fontSize: 15)),
        ],
      ),
    );
  }
}

/// Label above a figure, sized to its column.
class SummaryMetric extends StatelessWidget {
  final String label;
  final String value;

  const SummaryMetric({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: AppTypography.numericTable.copyWith(fontSize: 15)),
        ),
      ],
    );
  }
}

/// Round badge with the first letters of a name, tinted per name so rows are easy to scan.
class SymbolAvatar extends StatelessWidget {
  final String symbol;
  final double size;

  const SymbolAvatar({super.key, required this.symbol, this.size = 40});

  static const List<Color> _tints = [
    Color(0xFF64A8FF),
    Color(0xFF8E8CFF),
    Color(0xFFFFB340),
    Color(0xFFFF7E97),
    Color(0xFF70D7FF),
    Color(0xFFDA8FFF),
  ];

  @override
  Widget build(BuildContext context) {
    final letters = symbol.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
    final tint = _tints[symbol.codeUnits.fold<int>(0, (sum, c) => sum + c) % _tints.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: tint.withOpacity(0.18), shape: BoxShape.circle),
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(text: letters.length > 2 ? letters.substring(0, 2) : letters),
          textScaler: TextScaler.noScaling,
          style: AppTypography.labelMd.copyWith(color: tint, fontSize: size * 0.34, fontWeight: FontWeight.w700),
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
            style: AppTypography.headlineSm.copyWith(fontSize: 20, fontWeight: FontWeight.w700),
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
                style: AppTypography.labelMd.copyWith(color: AppColors.primary, fontSize: 14),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Top of a bottom sheet: grabber, title and a round close button.
class SheetHeader extends StatelessWidget {
  final String title;
  final VoidCallback onClose;

  /// Extra control shown before the close button.
  final Widget? trailing;

  const SheetHeader({super.key, required this.title, required this.onClose, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 36,
          height: 5,
          decoration: BoxDecoration(
            color: AppColors.segmentThumb,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: AppTypography.headlineMd,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailing != null) trailing!,
            IconButton(
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(backgroundColor: AppColors.surfaceHigh),
              icon: const Icon(Icons.close, size: 18, color: AppColors.onSurfaceVariant),
              onPressed: onClose,
            ),
          ],
        ),
      ],
    );
  }
}

/// Segmented control for choosing one of a few short options.
class SegmentedPicker<T> extends StatelessWidget {
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Fill and text of the chosen segment.
  final Color thumbColor;
  final Color thumbTextColor;

  final Color trackColor;

  const SegmentedPicker({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.thumbColor = AppColors.segmentThumb,
    this.thumbTextColor = AppColors.onSurface,
    this.trackColor = AppColors.surfaceContainer,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final option in options.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: option.key == selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(option.key),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
                    decoration: BoxDecoration(
                      color: option.key == selected ? thumbColor : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        option.value,
                        style: AppTypography.labelMd.copyWith(
                          fontSize: 13,
                          fontWeight: option.key == selected ? FontWeight.w600 : FontWeight.w500,
                          color: option.key == selected ? thumbTextColor : AppColors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Segmented control that switches the tabs of a screen.
class SegmentedTabBar extends StatelessWidget implements PreferredSizeWidget {
  final TabController controller;
  final List<String> labels;

  const SegmentedTabBar({super.key, required this.controller, required this.labels});

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        height: 40,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: TabBar(
          controller: controller,
          indicator: BoxDecoration(
            color: AppColors.segmentThumb,
            borderRadius: BorderRadius.circular(9),
          ),
          indicatorSize: TabBarIndicatorSize.tab,
          dividerColor: Colors.transparent,
          splashBorderRadius: BorderRadius.circular(9),
          labelPadding: const EdgeInsets.symmetric(horizontal: 6),
          labelColor: AppColors.onSurface,
          unselectedLabelColor: AppColors.onSurfaceVariant,
          labelStyle: AppTypography.labelMd.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
          unselectedLabelStyle: AppTypography.labelMd.copyWith(fontSize: 13),
          tabs: [
            for (final label in labels) Tab(height: 34, child: FittedBox(fit: BoxFit.scaleDown, child: Text(label))),
          ],
        ),
      ),
    );
  }
}
