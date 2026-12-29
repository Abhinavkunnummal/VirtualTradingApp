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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final portfolioAsync = ref.watch(portfolioProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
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
            SliverList(
              delegate: SliverChildListDelegate([
                _buildInstrumentTile(
                  ref: ref,
                  symbol: 'RELIANCE',
                  name: 'Reliance Industries Ltd.',
                  exchange: 'NSE',
                  onTap: () => _navigateToTradeWithSymbol(
                    context,
                    ref,
                    symbol: 'RELIANCE',
                    name: 'Reliance Industries Ltd.',
                    exchange: 'NSE',
                    category: 'EQUITY',
                    price: 2945.50,
                  ),
                ),
                _buildInstrumentTile(
                  ref: ref,
                  symbol: 'HDFCBANK',
                  name: 'HDFC Bank Limited',
                  exchange: 'NSE',
                  onTap: () => _navigateToTradeWithSymbol(
                    context,
                    ref,
                    symbol: 'HDFCBANK',
                    name: 'HDFC Bank Limited',
                    exchange: 'NSE',
                    category: 'EQUITY',
                    price: 1720.80,
                  ),
                ),
                _buildInstrumentTile(
                  ref: ref,
                  symbol: 'TCS',
                  name: 'Tata Consultancy Services',
                  exchange: 'NSE',
                  onTap: () => _navigateToTradeWithSymbol(
                    context,
                    ref,
                    symbol: 'TCS',
                    name: 'Tata Consultancy Services',
                    exchange: 'NSE',
                    category: 'EQUITY',
                    price: 4120.00,
                  ),
                ),
                _buildInstrumentTile(
                  ref: ref,
                  symbol: 'BTC/USD',
                  name: 'Bitcoin (24/7 Sandbox)',
                  exchange: 'CRYPTO',
                  onTap: () => _navigateToTradeWithSymbol(
                    context,
                    ref,
                    symbol: 'BTC/USDT',
                    name: 'Bitcoin (24/7 Sandbox)',
                    exchange: 'CRYPTO',
                    category: 'CRYPTO',
                    price: 77568.00,
                  ),
                ),
                _buildDisclaimer(),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, WidgetRef ref, String? displayName) {
    final unreadCount = ref.watch(unreadNotificationsCountProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
      child: Row(
        children: [
          SymbolAvatar(symbol: displayName ?? 'TradeVerse', size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Paper trading', style: AppTypography.labelSm, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  displayName ?? 'TradeVerse AI',
                  style: AppTypography.headlineSm.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: () => _showNotificationsSheet(context, ref),
            icon: Badge(
              isLabelVisible: unreadCount > 0,
              label: Text('$unreadCount'),
              backgroundColor: AppColors.primaryBrand,
              textColor: AppColors.onPrimary,
              child: const Icon(Icons.notifications_none, size: 24, color: AppColors.onSurface),
            ),
          ),
          IconButton(
            tooltip: 'Logout',
            icon: const Icon(Icons.logout, size: 22, color: AppColors.outline),
            onPressed: () async {
              await ref.read(authProvider.notifier).logout();
              if (context.mounted) {
                context.go('/login');
              }
            },
          ),
        ],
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
        borderRadius: BorderRadius.circular(28),
      ),
      child: child,
    );
  }

  Widget _buildPortfolioCard(PortfolioModel portfolio) {
    return HeroCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Virtual Capital (Simulated)',
            style: AppTypography.labelMd.copyWith(color: AppColors.onPrimaryContainer),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatRupees(portfolio.totalPortfolioValue),
              style: AppTypography.numericHeadline.copyWith(fontSize: 32, height: 1.2, color: Colors.white),
            ),
          ),
          const SizedBox(height: 8),
          HeroChangePill(
            value: portfolio.totalPnl,
            text: '${formatRupees(portfolio.totalPnl, signed: true)} (${portfolio.totalPnlPercent.toStringAsFixed(2)}%)',
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: HeroMetric(label: 'Cash available', value: formatRupees(portfolio.availableCash)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: HeroMetric(label: 'Invested', value: formatRupees(portfolio.investedValue)),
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
          icon: Icons.add_rounded,
          label: 'Add Cash',
          onTap: () => context.go('/portfolio'),
        ),
        _QuickActionButton(
          icon: Icons.receipt_long_outlined,
          label: 'Orders',
          onTap: () => context.push('/orders'),
        ),
        _QuickActionButton(
          icon: Icons.bookmark_border_rounded,
          label: 'Watchlist',
          onTap: () => context.go('/markets'),
        ),
        _QuickActionButton(
          icon: Icons.school_outlined,
          label: 'Learn AI',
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
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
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
                        style: AppTypography.labelMd.copyWith(color: AppColors.onSurfaceVariant),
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

  Widget _buildInstrumentTile({
    required WidgetRef ref,
    required String symbol,
    required String name,
    required String exchange,
    required VoidCallback onTap,
  }) {
    final live = ref.watch(liveQuoteForSymbolProvider(symbol == 'BTC/USD' ? 'BTC/USDT' : symbol));
    final isCrypto = exchange == 'CRYPTO' || symbol.contains('/');
    final currency = isCrypto || exchange == 'US' ? '\$' : '₹';
    final displayPrice = (live != null && live.price > 0) ? live.price : 0.0;
    final displayChange = live != null ? live.change : 0.0;
    final displayChangePct = live != null ? live.changePercent : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: InstrumentRowTile(
        key: ValueKey('watchlist_tile_$symbol'),
        symbol: symbol,
        name: name,
        exchange: exchange,
        category: isCrypto ? 'CRYPTO' : (exchange == 'US' ? 'US' : 'EQUITY'),
        price: displayPrice,
        change: displayChange,
        changePercent: displayChangePct,
        currency: currency,
        showSparkline: false,
        showTradeButton: false,
        showContractDetails: false,
        onTap: onTap,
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
              padding: const EdgeInsets.all(16),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.notifications, color: AppColors.primaryBrand, size: 20),
                        const SizedBox(width: 8),
                        Text('Notifications', style: AppTypography.headlineSm),
                      ],
                    ),
                    TextButton(
                      onPressed: () => ref.read(notificationsProvider.notifier).markAllAsRead(),
                      child: Text('Mark all as read', style: AppTypography.labelSm.copyWith(color: AppColors.primary)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              if (!n.read) {
                                ref.read(notificationsProvider.notifier).markAsRead(n.id);
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: n.read ? AppColors.surfaceLowest : AppColors.surfaceHighest.withOpacity(0.4),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: n.read ? AppColors.borderSubtle : AppColors.primaryBrand.withOpacity(0.4),
                                ),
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
                                            fontSize: 13,
                                            fontWeight: n.read ? FontWeight.w500 : FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          n.message,
                                          style: AppTypography.bodyMd.copyWith(
                                            fontSize: 11,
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
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(17),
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
