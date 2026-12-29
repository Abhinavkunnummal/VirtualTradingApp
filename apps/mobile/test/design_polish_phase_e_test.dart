import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradeverse_mobile/core/theme/app_colors.dart';
import 'package:tradeverse_mobile/core/theme/app_typography.dart';
import 'package:tradeverse_mobile/core/widgets/app_shimmer.dart';
import 'package:tradeverse_mobile/core/widgets/empty_state_view.dart';

void main() {
  group('Phase E - Theme & Typography Verification', () {
    test('Midnight color palette constants are configured', () {
      expect(AppColors.background, const Color(0xFF0B0A14));
      expect(AppColors.surfaceContainer, const Color(0xFF181629));
      expect(AppColors.borderSubtle, const Color(0xFF262339));
      expect(AppColors.kiteGreen, const Color(0xFF2FD6A0));
      expect(AppColors.kiteRed, const Color(0xFFFF6B7A));
      expect(AppColors.zerodhaBlue, const Color(0xFF7C6BFF));
    });

    testWidgets('Numeric typography styles contain tabular figures feature', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Text('123.45', style: AppTypography.numericTicker),
                Text('123.45', style: AppTypography.numericTable),
                Text('123.45', style: AppTypography.numericHeadline),
                Text('123.45', style: AppTypography.numericSubhead),
                Text('123.45', style: AppTypography.numericSmall),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const tabularFeature = FontFeature.tabularFigures();
      expect(AppTypography.numericTicker.fontFeatures, contains(tabularFeature));
      expect(AppTypography.numericTable.fontFeatures, contains(tabularFeature));
      expect(AppTypography.numericHeadline.fontFeatures, contains(tabularFeature));
      expect(AppTypography.numericSubhead.fontFeatures, contains(tabularFeature));
      expect(AppTypography.numericSmall.fontFeatures, contains(tabularFeature));
    });
  });

  group('Phase E - Shimmer Skeleton Widgets Verification', () {
    testWidgets('WatchlistSkeleton renders requested placeholder rows', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WatchlistSkeleton(count: 4),
          ),
        ),
      );
      expect(find.byType(WatchlistSkeleton), findsOneWidget);
      expect(find.byType(SkeletonBox), findsWidgets);
    });

    testWidgets('HoldingsSkeleton renders requested card placeholders', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HoldingsSkeleton(count: 3),
          ),
        ),
      );
      expect(find.byType(HoldingsSkeleton), findsOneWidget);
      expect(find.byType(SkeletonBox), findsWidgets);
    });

    testWidgets('OrdersSkeleton renders requested order card placeholders', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OrdersSkeleton(count: 3),
          ),
        ),
      );
      expect(find.byType(OrdersSkeleton), findsOneWidget);
      expect(find.byType(SkeletonBox), findsWidgets);
    });

    testWidgets('ChartSkeleton renders candlestick bar placeholders and OHLC bar', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ChartSkeleton(),
          ),
        ),
      );
      expect(find.byType(ChartSkeleton), findsOneWidget);
      expect(find.byType(SkeletonBox), findsWidgets);
    });
  });

  group('Phase E - EmptyStateView Verification', () {
    testWidgets('EmptyStateView renders title, message, and responds to action button', (WidgetTester tester) async {
      bool actionTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyStateView(
              icon: Icons.search_off_rounded,
              title: 'No Instruments Found',
              message: 'Check your search query or clear the active filter.',
              actionLabel: 'Show All Assets',
              onAction: () {
                actionTriggered = true;
              },
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.search_off_rounded), findsOneWidget);
      expect(find.text('No Instruments Found'), findsOneWidget);
      expect(find.text('Check your search query or clear the active filter.'), findsOneWidget);
      expect(find.text('Show All Assets'), findsOneWidget);

      await tester.tap(find.text('Show All Assets'));
      await tester.pump();
      expect(actionTriggered, isTrue);
    });
  });
}
