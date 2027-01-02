import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tradeverse_mobile/core/network/live_ticker_service.dart';
import 'package:tradeverse_mobile/core/theme/app_colors.dart';
import 'package:tradeverse_mobile/core/theme/app_typography.dart';
import 'package:tradeverse_mobile/core/widgets/app_surface.dart';
import 'package:tradeverse_mobile/core/widgets/app_shimmer.dart';
import 'package:tradeverse_mobile/core/widgets/empty_state_view.dart';
import 'package:tradeverse_mobile/shared/widgets/error_state_widget.dart';
import 'package:tradeverse_mobile/features/portfolio/presentation/providers/portfolio_provider.dart';
import 'package:tradeverse_mobile/features/portfolio/domain/portfolio_models.dart';

class PortfolioScreen extends ConsumerStatefulWidget {
  const PortfolioScreen({super.key});

  @override
  ConsumerState<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends ConsumerState<PortfolioScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        HapticFeedback.selectionClick();
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showTopUpModal() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final amountController = TextEditingController(text: '100000');
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 10,
              bottom: MediaQuery.of(context).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SheetHeader(title: 'Add Virtual Practice Funds', onClose: () => Navigator.of(ctx).pop()),
                const SizedBox(height: 4),
                Text(
                  'Top up fictional capital in your paper-trading sandbox. No real fiat deposit.',
                  style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
                ),
                const SizedBox(height: 16),

                // Quick preset chips
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [50000.0, 100000.0, 500000.0, 1000000.0].map((amt) {
                    final label = '+₹${(amt / 1000).toStringAsFixed(0)}K';
                    return ActionChip(
                      backgroundColor: AppColors.surfaceHigh,
                      label: Text(label, style: AppTypography.labelSm.copyWith(color: AppColors.primary)),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        amountController.text = amt.toStringAsFixed(0);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),

                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  style: AppTypography.bodyLg,
                  decoration: InputDecoration(
                    labelText: 'Amount (INR)',
                    prefixText: '₹ ',
                    prefixStyle: AppTypography.bodyLg.copyWith(color: AppColors.secondary),
                    filled: true,
                    fillColor: AppColors.surfaceHigh,
                  ),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                    label: const Text('Credit Virtual Funds'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryBrand,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () async {
                      HapticFeedback.mediumImpact();
                      final entered = double.tryParse(amountController.text) ?? 100000.0;
                      Navigator.of(ctx).pop();
                      final success = await ref.read(portfolioProvider.notifier).topUpVirtualFunds(entered);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              success
                                  ? 'Credited ₹${entered.toStringAsFixed(0)} in virtual sandbox funds.'
                                  : 'Top-up failed. Check connection.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showWithdrawModal(double currentCash) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final amountController = TextEditingController(
          text: currentCash > 50000 ? '50000' : currentCash.toStringAsFixed(0),
        );
        String? errorMessage;

        return StatefulBuilder(
          builder: (context, setModalState) => SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 10,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SheetHeader(title: 'Withdraw Virtual Funds', onClose: () => Navigator.of(ctx).pop()),
                  const SizedBox(height: 4),
                  Text(
                    'Available Cash: ₹${currentCash.toStringAsFixed(2)}. Virtual withdrawal for realism.',
                    style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <double>{
                      if (currentCash >= 10000) 10000.0,
                      if (currentCash >= 50000) 50000.0,
                      if (currentCash >= 100000) 100000.0,
                      currentCash,
                    }.map((amt) {
                      final label = amt == currentCash
                          ? 'Max (₹${amt.toStringAsFixed(0)})'
                          : '₹${(amt / 1000).toStringAsFixed(0)}K';
                      return ActionChip(
                        backgroundColor: AppColors.surfaceHigh,
                        label: Text(label, style: AppTypography.labelSm.copyWith(color: AppColors.primary)),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setModalState(() {
                            amountController.text = amt.toStringAsFixed(0);
                            errorMessage = null;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: amountController,
                    keyboardType: TextInputType.number,
                    style: AppTypography.bodyLg,
                    onChanged: (val) {
                      final entered = double.tryParse(val);
                      if (entered != null && entered > currentCash) {
                        setModalState(() => errorMessage =
                            'Amount exceeds available cash (₹${currentCash.toStringAsFixed(2)})');
                      } else if (errorMessage != null) {
                        setModalState(() => errorMessage = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Withdraw Amount (INR)',
                      prefixText: '₹ ',
                      prefixStyle: AppTypography.bodyLg.copyWith(color: AppColors.tertiary),
                      errorText: errorMessage,
                      filled: true,
                      fillColor: AppColors.surfaceHigh,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.arrow_circle_down_outlined, size: 18),
                      label: const Text('Withdraw Virtual Funds'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.tertiaryContainer,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final entered = double.tryParse(amountController.text) ?? 0.0;
                        if (entered <= 0) {
                          setModalState(() => errorMessage = 'Enter a valid amount greater than 0');
                          return;
                        }
                        if (entered > currentCash) {
                          setModalState(() => errorMessage =
                              'Amount exceeds available cash (₹${currentCash.toStringAsFixed(2)})');
                          return;
                        }
                        HapticFeedback.mediumImpact();
                        Navigator.of(ctx).pop();
                        final res =
                            await ref.read(portfolioProvider.notifier).withdrawVirtualFunds(entered);
                        final isSuccess = res['success'] == true;
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              isSuccess
                                  ? 'Withdrawn ₹${entered.toStringAsFixed(2)} from virtual sandbox funds.'
                                  : (res['message'] as String? ?? 'Withdrawal failed. Check balance or connection.'),
                            ),
                          ),
                        );
                      },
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

  void _showTransactionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Consumer(
        builder: (context, ref, _) {
          final txAsync = ref.watch(walletTransactionsProvider);
          return SafeArea(
            top: false,
            child: Container(
              height: (MediaQuery.of(context).size.height * 0.7).clamp(240.0, MediaQuery.of(context).size.height * 0.85),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SheetHeader(title: 'Wallet Transaction History', onClose: () => Navigator.of(ctx).pop()),
                  const SizedBox(height: 10),
                  Expanded(
                    child: txAsync.when(
                      data: (txList) {
                        if (txList.isEmpty) {
                          return const EmptyStateView(
                            icon: Icons.history_toggle_off_outlined,
                            title: 'No Wallet Transactions',
                            message: 'Virtual funds added, withdrawn, or trade realized P&L settlements will be recorded here.',
                          );
                        }
                        return ListView.builder(
                          physics: const BouncingScrollPhysics(),
                          itemCount: txList.length,
                          itemBuilder: (context, index) {
                            final tx = txList[index];
                            final isCredit =
                                tx.type == 'CAPITAL_TOPUP' || (tx.type == 'SQUARE_OFF' && tx.amount >= 0);
                            final color = isCredit ? AppColors.secondary : AppColors.tertiary;

                            return GroupedRow(
                              index: index,
                              count: txList.length,
                              color: AppColors.surfaceHigh,
                              separatorIndent: 60,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: color.withOpacity(0.12),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        isCredit ? Icons.arrow_downward : Icons.arrow_upward,
                                        size: 18,
                                        color: color,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            tx.description.isNotEmpty ? tx.description : tx.type,
                                            style: AppTypography.bodyMd.copyWith(fontWeight: FontWeight.w600),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${tx.createdAt.day}/${tx.createdAt.month}/${tx.createdAt.year} ${tx.createdAt.hour.toString().padLeft(2, '0')}:${tx.createdAt.minute.toString().padLeft(2, '0')} • Bal: ₹${tx.balanceAfter.toStringAsFixed(2)}',
                                            style: AppTypography.labelSm.copyWith(
                                              color: AppColors.outline,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${isCredit ? '+' : '-'}₹${tx.amount.abs().toStringAsFixed(2)}',
                                      style: AppTypography.numericTable.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: color,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        );
                      },
                      loading: () => const OrdersSkeleton(count: 4),
                      error: (err, _) => Center(child: Text(err.toString(), style: AppTypography.bodyMd)),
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

  static const List<double> _resetOptions = [500000, 1000000, 2500000, 5000000];

  Widget _buildResetOption(BuildContext sheetContext, double amt) {
    final formatted = '₹${(amt / 100000).toStringAsFixed(0)} Lakh';
    return ListTile(
      title: Text(formatted, style: AppTypography.numericTable.copyWith(fontWeight: FontWeight.w600, fontSize: 16)),
      subtitle: Text('Virtual Currency • No Real Money', style: AppTypography.labelSm),
      trailing: const Icon(CupertinoIcons.chevron_right, size: 16, color: AppColors.outline),
      onTap: () async {
        HapticFeedback.mediumImpact();
        Navigator.of(sheetContext).pop();
        final success = await ref.read(portfolioProvider.notifier).resetCapital(amt);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(success ? 'Sandbox balance reset to $formatted' : 'Reset failed. Check connection.')),
          );
        }
      },
    );
  }

  void _showResetCapitalModal() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 10,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SheetHeader(title: 'Reset Virtual Sandbox Capital', onClose: () => Navigator.of(ctx).pop()),
              const SizedBox(height: 6),
              Text(
                'Select starting virtual balance for your paper-trading account:',
                style: AppTypography.bodyMd,
              ),
              const SizedBox(height: 16),
              for (final (index, amt) in _resetOptions.indexed)
                GroupedRow(
                  index: index,
                  count: _resetOptions.length,
                  color: AppColors.surfaceHigh,
                  child: _buildResetOption(ctx, amt),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final portfolioAsync = ref.watch(portfolioProvider);
    final liveQuotes = ref.watch(liveQuotesProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        toolbarHeight: LargeTitle.toolbarHeight,
        centerTitle: false,
        title: const LargeTitle('Portfolio'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            tooltip: 'Add Virtual Funds',
            onPressed: _showTopUpModal,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reset Capital',
            onPressed: _showResetCapitalModal,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: portfolioAsync.when(
          data: (portfolio) => NestedScrollView(
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: _buildPortfolioSummary(portfolio),
                ),
              ),
              SliverPersistentHeader(
                pinned: true,
                delegate: _SliverAppBarDelegate(
                  SegmentedTabBar(
                    controller: _tabController,
                    labels: const ['Holdings (Delivery)', 'Positions (Intraday)'],
                  ),
                ),
              ),
            ],
            body: TabBarView(
              controller: _tabController,
              children: [
                _buildHoldingsList(portfolio.holdings, liveQuotes),
                _buildHoldingsList(portfolio.holdings, liveQuotes, showProduct: true),
              ],
            ),
          ),
          loading: () => const Padding(
            padding: EdgeInsets.all(16.0),
            child: HoldingsSkeleton(count: 5),
          ),
          error: (err, _) => ErrorStateWidget(
            title: 'Unable to Load Portfolio',
            message: err.toString(),
            onRetry: () => ref.refresh(portfolioProvider),
          ),
        ),
      ),
    );
  }

  Widget _buildPortfolioSummary(PortfolioModel portfolio) {
    return Column(
      children: [
        GroupedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Total Account Value',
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
                text:
                    '${formatRupees(portfolio.totalPnl, signed: true)} (${portfolio.totalPnlPercent.toStringAsFixed(2)}%)',
              ),
              const SizedBox(height: 18),
              _buildAllocationBar(portfolio),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: SummaryMetric(label: 'Cash', value: formatRupees(portfolio.availableCash))),
                  const SizedBox(width: 12),
                  Expanded(child: SummaryMetric(label: 'Invested', value: formatRupees(portfolio.investedValue))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SummaryMetric(label: 'Started with', value: formatRupees(portfolio.startingCapital)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _showTopUpModal();
                  },
                  child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Add Virtual Funds')),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 48,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _showWithdrawModal(portfolio.availableCash);
                  },
                  child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Withdraw')),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GroupedRow(
          index: 0,
          count: 2,
          separatorIndent: 52,
          child: LinkRow(
            icon: CupertinoIcons.doc_text,
            label: 'View Orders & Positions',
            onTap: () {
              HapticFeedback.selectionClick();
              context.push('/orders');
            },
          ),
        ),
        GroupedRow(
          index: 1,
          count: 2,
          child: LinkRow(
            icon: CupertinoIcons.clock,
            label: 'Transaction History',
            onTap: () {
              HapticFeedback.lightImpact();
              _showTransactionsSheet();
            },
          ),
        ),
      ],
    );
  }

  /// Share of the account that is invested; the rest of the bar is cash.
  Widget _buildAllocationBar(PortfolioModel portfolio) {
    final total = portfolio.investedValue + portfolio.availableCash;
    final invested = total > 0 ? (portfolio.investedValue / total).clamp(0.0, 1.0) : 0.0;
    return Semantics(
      label: '${(invested * 100).toStringAsFixed(0)} percent invested',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: invested,
          minHeight: 8,
          color: AppColors.primary,
          backgroundColor: AppColors.surfaceHighest,
        ),
      ),
    );
  }

  Widget _buildHoldingsList(
    List<HoldingModel> holdings,
    Map<String, LiveQuote> liveQuotes, {
    bool showProduct = false,
  }) {
    if (holdings.isEmpty) {
      return EmptyStateView(
        icon: Icons.account_balance_wallet_outlined,
        title: showProduct ? 'No Open Positions' : 'No Active Holdings',
        message: 'Your virtual portfolio is empty. Execute simulated trades to start investing.',
        actionLabel: 'Discover Markets',
        onAction: () {
          HapticFeedback.lightImpact();
          context.go('/markets');
        },
      );
    }

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, MediaQuery.paddingOf(context).bottom + 16),
      itemCount: holdings.length,
      itemBuilder: (context, index) {
        final h = holdings[index];
        final symKey = h.symbol.toUpperCase();
        final isCrypto = symKey.contains('/') || ['BTC', 'ETH', 'SOL'].any((c) => symKey.contains(c));
        final currency = (isCrypto || h.exchange == 'US') ? '\$' : '₹';

        final liveQuote = liveQuotes[symKey];
        final ltp = (liveQuote != null && liveQuote.price > 0) ? liveQuote.price : h.ltp;
        final invested = h.quantity * h.averageBuyPrice;
        final currentVal = h.quantity * ltp;
        final pnl = currentVal - invested;
        final pnlPct = invested > 0 ? (pnl / invested) * 100 : 0.0;
        final isPos = pnl >= 0;

        return GroupedRow(
          index: index,
          count: holdings.length,
          separatorIndent: 68,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SymbolAvatar(symbol: h.symbol),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        h.symbol,
                        style: AppTypography.headlineSm.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        showProduct ? '${h.quantity} lots • ${h.product}' : '${h.quantity} lots',
                        style: AppTypography.bodyMd.copyWith(fontSize: 12, color: AppColors.outline),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Avg $currency${h.averageBuyPrice.toStringAsFixed(2)}',
                        style: AppTypography.bodyMd.copyWith(fontSize: 12, color: AppColors.outline),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$currency${currentVal.toStringAsFixed(2)}',
                          style: AppTypography.numericTable.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${isPos ? '+' : ''}$currency${pnl.toStringAsFixed(2)} (${pnlPct.toStringAsFixed(2)}%)',
                          style: AppTypography.numericTable.copyWith(
                            color: isPos ? AppColors.secondary : AppColors.tertiary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'LTP $currency${ltp.toStringAsFixed(2)}',
                          style: AppTypography.bodyMd.copyWith(fontSize: 12, color: AppColors.outline),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  final SegmentedTabBar tabBar;

  _SliverAppBarDelegate(this.tabBar);

  @override
  double get minExtent => tabBar.preferredSize.height;
  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: AppColors.background,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(_SliverAppBarDelegate oldDelegate) {
    return false;
  }
}
