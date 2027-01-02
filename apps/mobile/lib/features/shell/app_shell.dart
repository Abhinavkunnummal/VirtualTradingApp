import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/network/live_ticker_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

class AppShell extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const AppShell({
    super.key,
    required this.navigationShell,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  DateTime? _lastBackPressTime;

  void _onItemTapped(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  void _handleBackPress() {
    final currentIndex = widget.navigationShell.currentIndex;

    // 1. If currently on a secondary tab (Markets, Trade, Community, Portfolio),
    // navigate back to the Home tab (index 0) instead of closing the app!
    if (currentIndex != 0) {
      widget.navigationShell.goBranch(0);
      return;
    }

    // 2. If on the Home tab (index 0), require a double-tap within 2 seconds to exit
    final now = DateTime.now();
    if (_lastBackPressTime == null || now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
      _lastBackPressTime = now;
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.info_outline, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                'Press back again to exit TradeVerse',
                style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
              ),
            ],
          ),
          backgroundColor: AppColors.surfaceHighest,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    // 3. User pressed back twice within 2 seconds on the Home screen -> Exit app cleanly
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = widget.navigationShell.currentIndex;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackPress();
      },
      child: Scaffold(
        // Lists scroll behind the translucent tab bar; screens add its height to their bottom padding.
        extendBody: true,
        body: Column(
          children: [
            const _ServerWakingBanner(),
            Expanded(child: widget.navigationShell),
          ],
        ),
        bottomNavigationBar: _TabBar(currentIndex: currentIndex, onTap: _onItemTapped),
      ),
    );
  }
}

/// Translucent tab bar, flush with the bottom edge.
class _TabBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _TabBar({required this.currentIndex, required this.onTap});

  static const List<(String, IconData, IconData)> _items = [
    ('Home', CupertinoIcons.house, CupertinoIcons.house_fill),
    ('Markets', CupertinoIcons.chart_bar, CupertinoIcons.chart_bar_fill),
    ('Trade', CupertinoIcons.arrow_up_arrow_down_circle, CupertinoIcons.arrow_up_arrow_down_circle_fill),
    ('Community', CupertinoIcons.bubble_left_bubble_right, CupertinoIcons.bubble_left_bubble_right_fill),
    ('Portfolio', CupertinoIcons.chart_pie, CupertinoIcons.chart_pie_fill),
  ];

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: AppColors.barFill,
            border: Border(top: BorderSide(color: AppColors.borderSubtle, width: 0.5)),
          ),
          child: SafeArea(
            top: false,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    for (final (index, (label, icon, activeIcon)) in _items.indexed)
                      _TabBarItem(
                        label: label,
                        icon: index == currentIndex ? activeIcon : icon,
                        isActive: index == currentIndex,
                        onTap: () => onTap(index),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabBarItem extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isActive;
  final VoidCallback onTap;

  const _TabBarItem({
    required this.label,
    required this.icon,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive ? AppColors.primary : AppColors.outline;
    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 25, color: color),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: AppTypography.labelSm.copyWith(fontSize: 10, color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explains empty prices while the hosted server wakes from idle.
class _ServerWakingBanner extends ConsumerWidget {
  const _ServerWakingBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<bool>(
      valueListenable: ref.watch(liveQuotesProvider.notifier).isWaitingForServer,
      builder: (context, waiting, _) {
        if (!waiting) return const SizedBox.shrink();
        return Material(
          color: AppColors.surfaceContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryBrand),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Connecting to live prices. The server can take up to a minute to wake up.',
                      style: AppTypography.labelSm,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
