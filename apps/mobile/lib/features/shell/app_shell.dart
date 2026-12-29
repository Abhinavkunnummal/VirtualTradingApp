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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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
        body: Column(
          children: [
            const _ServerWakingBanner(),
            Expanded(child: widget.navigationShell),
          ],
        ),
        bottomNavigationBar: _FloatingNavBar(currentIndex: currentIndex, onTap: _onItemTapped),
      ),
    );
  }
}

/// Floating tab bar. The middle destination is the app's main action, so it is always filled.
class _FloatingNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _FloatingNavBar({required this.currentIndex, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        height: 66,
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(24),
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              children: [
                _NavBarItem(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home_rounded,
                  label: 'Home',
                  isActive: currentIndex == 0,
                  onTap: () => onTap(0),
                ),
                _NavBarItem(
                  icon: Icons.candlestick_chart_outlined,
                  activeIcon: Icons.candlestick_chart,
                  label: 'Markets',
                  isActive: currentIndex == 1,
                  onTap: () => onTap(1),
                ),
                _NavBarItem(
                  icon: Icons.swap_vert_rounded,
                  activeIcon: Icons.swap_vert_rounded,
                  label: 'Trade',
                  isActive: currentIndex == 2,
                  isPrimaryAction: true,
                  onTap: () => onTap(2),
                ),
                _NavBarItem(
                  icon: Icons.forum_outlined,
                  activeIcon: Icons.forum_rounded,
                  label: 'Community',
                  isActive: currentIndex == 3,
                  onTap: () => onTap(3),
                ),
                _NavBarItem(
                  icon: Icons.pie_chart_outline_rounded,
                  activeIcon: Icons.pie_chart_rounded,
                  label: 'Portfolio',
                  isActive: currentIndex == 4,
                  onTap: () => onTap(4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavBarItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isActive;
  final bool isPrimaryAction;
  final VoidCallback onTap;

  const _NavBarItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isActive,
    required this.onTap,
    this.isPrimaryAction = false,
  });

  @override
  Widget build(BuildContext context) {
    final Color iconColor;
    final Color pillColor;
    if (isPrimaryAction) {
      iconColor = AppColors.onPrimary;
      pillColor = AppColors.primaryBrand;
    } else {
      iconColor = isActive ? AppColors.primary : AppColors.outline;
      pillColor = isActive ? AppColors.primaryBrand.withOpacity(0.22) : Colors.transparent;
    }

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 30,
                decoration: BoxDecoration(
                  color: pillColor,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(isActive ? activeIcon : icon, size: 22, color: iconColor),
              ),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: AppTypography.labelSm.copyWith(
                    color: isActive ? AppColors.primary : AppColors.outline,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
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
