import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tradeverse_mobile/core/network/live_ticker_service.dart';
import 'package:tradeverse_mobile/core/theme/app_colors.dart';
import 'package:tradeverse_mobile/core/theme/app_typography.dart';
import 'package:tradeverse_mobile/core/widgets/app_surface.dart';
import 'package:tradeverse_mobile/shared/widgets/demo_mode_banner.dart';
import 'package:tradeverse_mobile/shared/widgets/loading_state_widget.dart';
import 'package:tradeverse_mobile/shared/widgets/error_state_widget.dart';
import 'package:tradeverse_mobile/features/auth/presentation/providers/auth_provider.dart';
import 'package:tradeverse_mobile/features/portfolio/presentation/providers/portfolio_provider.dart';
import 'package:tradeverse_mobile/features/portfolio/domain/portfolio_models.dart';
import 'package:tradeverse_mobile/features/notifications/presentation/providers/notification_provider.dart';
import 'package:tradeverse_mobile/features/markets/domain/market_models.dart';
import 'package:tradeverse_mobile/features/markets/presentation/providers/markets_provider.dart';
import 'package:tradeverse_mobile/features/trade/presentation/providers/order_provider.dart';
import 'package:tradeverse_mobile/shared/widgets/instrument_row_tile.dart';
import 'package:tradeverse_mobile/shared/widgets/instrument_price_column.dart';

class HomeDashboardScreen extends ConsumerWidget {
  const HomeDashboardScreen({super.key});

  static const List<({String symbol, String name, String exchange, String category, double price})> _trending = [
    (symbol: 'RELIANCE', name: 'Reliance Industries Ltd.', exchange: 'NSE', category: 'EQUITY', price: 2945.50),
    (symbol: 'HDFCBANK', name: 'HDFC Bank Limited', exchange: 'NSE', category: 'EQUITY', price: 1720.80),
    (symbol: 'TCS', name: 'Tata Consultancy Services', exchange: 'NSE', category: 'EQUITY', price: 4120.00),
    (symbol: 'BTC/USDT', name: 'Bitcoin', exchange: 'CRYPTO', category: 'CRYPTO', price: 77568.00),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final portfolioAsync = ref.watch(portfolioProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            // Top App Bar
            SliverToBoxAdapter(
              child: _buildHeader(context, ref, authState.user?.displayName),
            ),
            // Explicit Demo Mode Banner (if in demo mode)
            if (authState.isDemoMode)
              SliverToBoxAdapter(
                child: DemoModeBanner(
                  onLoginTap: () => context.go('/login'),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: portfolioAsync.when(
                  data: (portfolio) => _buildPortfolioCard(portfolio),
                  loading: () => _buildPortfolioPlaceholder(
                    const LoadingStateWidget(message: 'Calculating sandbox portfolio value...'),
                  ),
                  error: (err, _) => _buildPortfolioPlaceholder(
                    ErrorStateWidget(
                      title: 'Portfolio Offline',
                      message: 'Using cached sandbox telemetry.',
                      onRetry: () => ref.refresh(portfolioProvider),
                    ),
                  ),
                ),
              ),
            ),
            // Quick Action Buttons
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: _buildQuickActions(context),
              ),
            ),
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 20, 16, 10),
                child: SectionHeader(title: 'Live Ticker Stream'),
              ),
            ),
            SliverToBoxAdapter(
              child: _buildTickerStream(context, ref),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 22, 8, 8),
                child: SectionHeader(
                  title: 'Trending Instruments',
                  actionLabel: 'View All',
                  onAction: () => context.go('/markets'),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    for (final (index, item) in _trending.indexed)
                      GroupedRow(
                        index: index,
                        count: _trending.length,
                        separatorIndent: 68,
                        child: _buildInstrumentTile(context, ref, item),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(child: _buildDisclaimer()),
            // Clears the translucent tab bar
            SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, WidgetRef ref, String? displayName) {
    final unreadCount = ref.watch(unreadNotificationsCountProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName ?? 'TradeVerse AI',
                  style: AppTypography.bodyMd.copyWith(color: AppColors.outline, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
                const LargeTitle('Summary'),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: () => _showNotificationsSheet(context, ref),
            icon: Badge(
              isLabelVisible: unreadCount > 0,
              label: Text('$unreadCount'),
              backgroundColor: AppColors.tertiaryContainer,
              textColor: Colors.white,
              child: const Icon(Icons.notifications_none, size: 26, color: AppColors.primary),
            ),
          ),
          IconButton(
            tooltip: 'Account',
            onPressed: () => _showAccountSheet(context, ref),
            icon: SymbolAvatar(symbol: displayName ?? 'TradeVerse', size: 34),
          ),
        ],
      ),
    );
  }

  void _showAccountSheet(BuildContext context, WidgetRef ref) {
    final user = ref.read(authProvider).user;
    final email = user?.email ?? '';

    void openFromSheet(BuildContext sheetContext, String route) {
      Navigator.of(sheetContext).pop();
      context.push(route);
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader(title: 'Account', onClose: () => Navigator.of(ctx).pop()),
              const SizedBox(height: 12),
              GroupedRow(
                index: 0,
                count: 1,
                color: AppColors.surfaceHigh,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      SymbolAvatar(symbol: user?.displayName ?? 'TradeVerse', size: 52),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user?.displayName ?? 'TradeVerse AI',
                              style: AppTypography.headlineSm.copyWith(fontSize: 17),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              email.isNotEmpty ? email : 'Paper trading',
                              style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              GroupedRow(
                index: 0,
                count: 2,
                color: AppColors.surfaceHigh,
                separatorIndent: 52,
                child: LinkRow(
                  icon: CupertinoIcons.doc_text,
                  label: 'Orders & Positions',
                  onTap: () => openFromSheet(ctx, '/orders'),
                ),
              ),
              GroupedRow(
                index: 1,
                count: 2,
                color: AppColors.surfaceHigh,
                child: LinkRow(
                  icon: CupertinoIcons.book,
                  label: 'Learn',
                  onTap: () => openFromSheet(ctx, '/learn'),
                ),
              ),
              const SizedBox(height: 20),
              GroupedRow(
                index: 0,
                count: 1,
                color: AppColors.surfaceHigh,
                child: LinkRow(
                  icon: Icons.logout,
                  label: 'Log Out',
                  color: AppColors.tertiary,
                  showChevron: false,
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await ref.read(authProvider.notifier).logout();
                    if (context.mounted) context.go('/login');
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDisclaimer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Text(
        'Paper Trading Mode • Fictional Capital • No Real Money at Risk',
        textAlign: TextAlign.center,
        style: AppTypography.labelSm.copyWith(fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _buildPortfolioPlaceholder(Widget child) {
    return Container(
      height: 200,
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(GroupedCard.radius),
      ),
      child: child,
    );
  }

  Widget _buildPortfolioCard(PortfolioModel portfolio) {
    return GroupedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Virtual Capital (Simulated)',
            style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatRupees(portfolio.totalPortfolioValue),
              style: AppTypography.numericHeadline.copyWith(fontSize: 36, height: 1.2, letterSpacing: -1.2),
            ),
          ),
          const SizedBox(height: 4),
          ChangeLabel(
            value: portfolio.totalPnl,
            text: '${formatRupees(portfolio.totalPnl, signed: true)} (${portfolio.totalPnlPercent.toStringAsFixed(2)}%)',
          ),
          const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider()),
          Row(
            children: [
              Expanded(
                child: SummaryMetric(label: 'Cash available', value: formatRupees(portfolio.availableCash)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: SummaryMetric(label: 'Invested', value: formatRupees(portfolio.investedValue)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context) {
    return Row(
      children: [
        _QuickActionButton(
          icon: CupertinoIcons.plus,
          label: 'Add Cash',
          onTap: () => context.go('/portfolio'),
        ),
        _QuickActionButton(
          icon: CupertinoIcons.doc_text,
          label: 'Orders',
          onTap: () => context.push('/orders'),
        ),
        _QuickActionButton(
          icon: CupertinoIcons.search,
          label: 'Find',
          onTap: () => context.go('/markets'),
        ),
        _QuickActionButton(
          icon: CupertinoIcons.book,
          label: 'Learn',
          onTap: () => context.push('/learn'),
        ),
      ],
    );
  }

  void _navigateToTradeWithSymbol(
    BuildContext context,
    WidgetRef ref, {
    required String symbol,
    required String name,
    required String exchange,
    required String category,
    required double price,
  }) {
    final instruments = ref.read(marketOverviewProvider).valueOrNull ?? [];
    final cleanSymbol = symbol.trim().toUpperCase();
    final matched = instruments.firstWhere(
      (i) => i.symbol.toUpperCase() == cleanSymbol || i.symbol.toUpperCase() == cleanSymbol.replaceAll(' ', ''),
      orElse: () => InstrumentModel(
        symbol: symbol,
        name: name,
        exchange: exchange,
        category: category,
        price: price,
        change: 0.0,
        changePercent: 0.0,
        isPositive: true,
      ),
    );
    ref.read(selectedTradeInstrumentProvider.notifier).state = matched;
    context.go('/trade');
  }

  Widget _buildTickerStream(BuildContext context, WidgetRef ref) {
    final tickers = [
      {'symbol': 'NIFTY 50', 'name': 'Nifty 50 Index', 'exchange': 'NSE', 'category': 'INDEX', 'price': 24852.15},
      {'symbol': 'BANKNIFTY', 'name': 'Nifty Bank Index', 'exchange': 'NSE', 'category': 'INDEX', 'price': 51820.00},
      {'symbol': 'SENSEX', 'name': 'BSE Sensex Index', 'exchange': 'BSE', 'category': 'INDEX', 'price': 81420.30},
      {'symbol': 'BTC/USDT', 'name': 'Bitcoin 24/7 Sandbox', 'exchange': 'CRYPTO', 'category': 'CRYPTO', 'price': 77568.00},
      {'symbol': 'GOLD 1KG', 'name': 'MCX Gold Futures', 'exchange': 'MCX', 'category': 'COMMODITY', 'price': 78450.00},
      {'symbol': 'TSLA', 'name': 'Tesla Inc.', 'exchange': 'US', 'category': 'US', 'price': 258.40},
    ];

    return SizedBox(
      height: 104,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: tickers.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final t = tickers[index];
          final sym = t['symbol'] as String;
          final live = ref.watch(liveQuoteForSymbolProvider(sym));
          final currency = t['category'] == 'US' || t['category'] == 'CRYPTO' ? '\$' : '₹';
          final priceVal = (live != null && live.price > 0) ? live.price : 0.0;
          final changeVal = live != null ? live.change : 0.0;
          final changePctVal = live != null ? live.changePercent : 0.0;

          return Material(
            color: AppColors.surfaceContainer,
            borderRadius: BorderRadius.circular(GroupedCard.radius),
            child: InkWell(
              borderRadius: BorderRadius.circular(GroupedCard.radius),
              onTap: () => _navigateToTradeWithSymbol(
                context,
                ref,
                symbol: sym,
                name: t['name'] as String,
                exchange: t['exchange'] as String,
                category: t['category'] as String,
                price: priceVal > 0 ? priceVal : (t['price'] as num).toDouble(),
              ),
              child: SizedBox(
                width: 148,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        sym,
                        style: AppTypography.labelMd.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: InstrumentPriceColumn(
                          price: priceVal,
                          change: changeVal,
                          changePercent: changePctVal,
                          currency: currency,
                          isCrypto: t['category'] == 'CRYPTO',
                          showChangeNominal: false,
                          minWidth: 60,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInstrumentTile(
    BuildContext context,
    WidgetRef ref,
    ({String symbol, String name, String exchange, String category, double price}) item,
  ) {
    final live = ref.watch(liveQuoteForSymbolProvider(item.symbol));
    return InstrumentRowTile(
      key: ValueKey('watchlist_tile_${item.symbol}'),
      symbol: item.symbol,
      name: item.name,
      exchange: item.exchange,
      category: item.category,
      price: live?.price ?? 0.0,
      change: live?.change ?? 0.0,
      changePercent: live?.changePercent ?? 0.0,
      currency: item.category == 'CRYPTO' ? '\$' : '₹',
      showSparkline: false,
      showTradeButton: false,
      showContractDetails: false,
      onTap: () => _navigateToTradeWithSymbol(
        context,
        ref,
        symbol: item.symbol,
        name: item.name,
        exchange: item.exchange,
        category: item.category,
        price: item.price,
      ),
    );
  }

  void _showNotificationsSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Consumer(
        builder: (context, ref, _) {
          final notifsAsync = ref.watch(notificationsProvider);

          return SafeArea(
            top: false,
            child: Container(
              height: (MediaQuery.of(context).size.height * 0.75).clamp(240.0, MediaQuery.of(context).size.height * 0.85),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SheetHeader(title: 'Notifications', onClose: () => Navigator.of(ctx).pop()),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => ref.read(notificationsProvider.notifier).markAllAsRead(),
                    child: const Text('Mark all as read'),
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: notifsAsync.when(
                    data: (items) {
                      if (items.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.notifications_off_outlined, size: 48, color: AppColors.outline),
                              const SizedBox(height: 12),
                              Text('No notifications yet', style: AppTypography.bodyMd),
                            ],
                          ),
                        );
                      }

                      return ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final n = items[index];
                          Color iconColor = AppColors.primaryBrand;
                          IconData iconData = Icons.notifications;

                          if (n.type == 'ORDER_FILL') {
                            iconColor = AppColors.secondary;
                            iconData = Icons.check_circle;
                          } else if (n.type == 'BRACKET_OCO') {
                            iconColor = AppColors.primary;
                            iconData = Icons.alt_route;
                          } else if (n.type == 'TRAILING_STOP') {
                            iconColor = AppColors.warning;
                            iconData = Icons.trending_up;
                          } else if (n.type == 'TOPUP') {
                            iconColor = AppColors.secondary;
                            iconData = Icons.account_balance_wallet;
                          } else if (n.type == 'ORDER_CANCEL') {
                            iconColor = AppColors.tertiary;
                            iconData = Icons.cancel;
                          }

                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              if (!n.read) {
                                ref.read(notificationsProvider.notifier).markAsRead(n.id);
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceHigh,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(iconData, size: 20, color: iconColor),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          n.title,
                                          style: AppTypography.bodyLg.copyWith(
                                            fontSize: 15,
                                            fontWeight: n.read ? FontWeight.w500 : FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          n.message,
                                          style: AppTypography.bodyMd.copyWith(
                                            color: AppColors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!n.read)
                                    Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.only(top: 4, left: 6),
                                      decoration: const BoxDecoration(
                                        color: AppColors.primaryBrand,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (err, _) => Center(child: Text('Error loading notifications', style: AppTypography.bodyMd)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  }
}

class _QuickActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 22, color: AppColors.primary),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: AppTypography.labelMd.copyWith(color: AppColors.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
