import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tradeverse_mobile/core/network/live_ticker_service.dart';
import 'package:tradeverse_mobile/core/theme/app_colors.dart';
import 'package:tradeverse_mobile/core/theme/app_typography.dart';
import 'package:tradeverse_mobile/core/widgets/app_surface.dart';
import 'package:tradeverse_mobile/features/auth/presentation/providers/auth_provider.dart';
import 'package:tradeverse_mobile/features/markets/presentation/providers/markets_provider.dart';
import 'package:tradeverse_mobile/features/trade/presentation/widgets/candlestick_chart_view.dart';
import 'package:tradeverse_mobile/features/trade/presentation/providers/order_provider.dart';
import 'package:tradeverse_mobile/features/trade/presentation/widgets/order_confirmation_sheet.dart';
import 'package:tradeverse_mobile/features/portfolio/presentation/providers/portfolio_provider.dart';
import 'package:tradeverse_mobile/shared/widgets/instrument_price_column.dart';

class TradeScreen extends ConsumerStatefulWidget {
  const TradeScreen({super.key});

  @override
  ConsumerState<TradeScreen> createState() => _TradeScreenState();
}

class _TradeScreenState extends ConsumerState<TradeScreen> {
  bool _isBuy = true;
  String _product = 'CNC'; // CNC (Delivery), MIS (Intraday), NRML (Options)
  String _optionType = 'CE'; // CE (Call) or PE (Put)
  double? _selectedStrike;
  String _orderType = 'MARKET'; // MARKET, LIMIT, SL, SL_M
  String _orderVariety = 'REGULAR'; // REGULAR, COVER, BRACKET
  double _quantity = 10.0;
  double? _customPrice;
  double? _targetPrice;
  double? _stopLossPrice;
  double? _trailingStopLoss;
  bool _enableTrailing = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final sym = ref.read(selectedTradeInstrumentProvider).symbol;
      if (sym.isNotEmpty) {
        ref.read(liveQuotesProvider.notifier).trackSymbol(sym);
      }
    });
  }

  double _getRequiredMargin(double currentLtp) {
    final effectivePrice = _orderType == 'MARKET' ? currentLtp : (_customPrice ?? currentLtp);
    if (_product == 'NRML') {
      final premium = (currentLtp * 0.008); // Options premium ~0.8%
      return _quantity * premium;
    }
    final raw = _quantity * effectivePrice;
    return _product == 'MIS' ? raw / 5 : raw; // 5x leverage for MIS
  }

  double get _brokerage => 20.00;
  double _getTaxes(double currentLtp) => _getRequiredMargin(currentLtp) * 0.001;

  void _showErrorToast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.errorContainer,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: AppColors.error, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(message, style: AppTypography.bodyMd.copyWith(color: AppColors.onError))),
          ],
        ),
      ),
    );
  }

  Future<void> _executeOrder(String symbol, String exchange, double currentLtp) async {
    final effectivePrice = _orderType == 'MARKET' ? currentLtp : (_customPrice ?? currentLtp);

    // Client-side validations for Cover and Bracket orders
    if (_orderVariety == 'COVER') {
      final sl = _stopLossPrice ?? (_isBuy ? effectivePrice * 0.98 : effectivePrice * 1.02);
      if (_isBuy && sl >= effectivePrice) {
        _showErrorToast('Cover order stop-loss must be lower than entry price (₹${effectivePrice.toStringAsFixed(2)})');
        return;
      }
      if (!_isBuy && sl <= effectivePrice) {
        _showErrorToast('Cover order stop-loss must be higher than entry price (₹${effectivePrice.toStringAsFixed(2)})');
        return;
      }
    }

    if (_orderVariety == 'BRACKET') {
      final target = _targetPrice ?? (_isBuy ? effectivePrice * 1.02 : effectivePrice * 0.98);
      final sl = _stopLossPrice ?? (_isBuy ? effectivePrice * 0.98 : effectivePrice * 1.02);
      if (_isBuy) {
        if (target <= effectivePrice) {
          _showErrorToast('Bracket target must be higher than entry price (₹${effectivePrice.toStringAsFixed(2)})');
          return;
        }
        if (sl >= effectivePrice) {
          _showErrorToast('Bracket stop-loss must be lower than entry price (₹${effectivePrice.toStringAsFixed(2)})');
          return;
        }
      } else {
        if (target >= effectivePrice) {
          _showErrorToast('Bracket target must be lower than entry price (₹${effectivePrice.toStringAsFixed(2)})');
          return;
        }
        if (sl <= effectivePrice) {
          _showErrorToast('Bracket stop-loss must be higher than entry price (₹${effectivePrice.toStringAsFixed(2)})');
          return;
        }
      }
    }

    setState(() => _isSubmitting = true);

    try {
      final result = await ref.read(submitOrderProvider).submitOrder(
            symbol: symbol,
            exchange: exchange,
            side: _isBuy ? 'BUY' : 'SELL',
            orderType: _orderType,
            product: _product,
            quantity: _quantity,
            limitPrice: _orderType == 'MARKET' ? null : (_customPrice ?? currentLtp),
            orderVariety: _orderVariety,
            targetPrice: _orderVariety == 'BRACKET'
                ? (_targetPrice ?? (_isBuy ? effectivePrice * 1.02 : effectivePrice * 0.98))
                : null,
            stopLossPrice: (_orderVariety == 'COVER' || _orderVariety == 'BRACKET')
                ? (_stopLossPrice ?? (_isBuy ? effectivePrice * 0.98 : effectivePrice * 1.02))
                : null,
            trailingStopLoss:
                (_orderVariety == 'BRACKET' && _enableTrailing) ? (_trailingStopLoss ?? 2.0) : null,
          );

      if (!mounted) return;
      setState(() => _isSubmitting = false);

      final isSuccess = result['success'] == true;
      final message = result['message'] as String? ?? 'Execution status';
      final execution = result['execution'] as Map<String, dynamic>?;

      if (isSuccess) {
        HapticFeedback.heavyImpact();
        OrderConfirmationSheet.show(
          context,
          symbol: symbol,
          exchange: exchange,
          side: _isBuy ? 'BUY' : 'SELL',
          orderType: _orderType,
          product: _product,
          quantity: _quantity,
          price: (execution?['executionPrice'] as num?)?.toDouble() ?? effectivePrice,
          marginUsed: _getRequiredMargin(currentLtp),
          fees: (execution?['fees'] as num?)?.toDouble() ?? _brokerage,
          isPending: _orderType != 'MARKET',
          isExit: false,
        );
      } else {
        HapticFeedback.mediumImpact();
        final isInsufficient = message.toLowerCase().contains('insufficient');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.errorContainer,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            content: Row(
              children: [
                const Icon(Icons.error_outline, color: AppColors.error, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    style: AppTypography.bodyMd.copyWith(color: AppColors.onError),
                  ),
                ),
              ],
            ),
            action: isInsufficient
                ? SnackBarAction(
                    label: 'ADD FUNDS',
                    textColor: Colors.amber,
                    onPressed: () => context.go('/portfolio'),
                  )
                : null,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppColors.errorContainer, content: Text(e.toString())),
        );
      }
    }
  }

  void _showOrderHistorySheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Consumer(
        builder: (context, ref, _) {
          final historyAsync = ref.watch(orderHistoryProvider);

          return SafeArea(
            top: false,
            child: SizedBox(
              height: (MediaQuery.of(context).size.height * 0.75).clamp(200.0, MediaQuery.of(context).size.height * 0.85),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SheetHeader(title: 'Simulated Order Book', onClose: () => Navigator.of(ctx).pop()),
                    const SizedBox(height: 8),
                    Expanded(
                      child: historyAsync.when(
                    data: (orders) {
                      if (orders.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.outline),
                              const SizedBox(height: 10),
                              Text('No orders placed yet.', style: AppTypography.bodyMd),
                              const SizedBox(height: 4),
                              Text('Execute a simulated trade to see it live here.', style: AppTypography.labelSm.copyWith(color: AppColors.outline)),
                            ],
                          ),
                        );
                      }
                      return ListView.separated(
                        physics: const BouncingScrollPhysics(),
                        itemCount: orders.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final o = orders[index];
                          final isBuy = o['side'] == 'BUY';
                          final sym = o['symbol'] as String? ?? '';
                          final isCrypto = sym.contains('/') || ['BTC', 'ETH', 'SOL'].any((c) => sym.contains(c));
                          final curr = (isCrypto || o['exchange'] == 'US') ? '\$' : '₹';
                          final qty = o['quantity'] ?? 1;
                          final avgPrice = (o['averagePrice'] as num?)?.toDouble() ?? 0.0;
                          final totalVal = avgPrice * (qty is int ? qty : (qty as num).toInt());
                          final status = o['status'] as String? ?? 'FILLED';
                          final product = o['product'] as String? ?? 'MIS';

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHigh,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: (isBuy ? AppColors.secondary : AppColors.tertiary).withOpacity(0.15),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            o['side'] as String? ?? 'BUY',
                                            style: AppTypography.labelSm.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: isBuy ? AppColors.secondary : AppColors.tertiary,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(sym, style: AppTypography.bodyLg.copyWith(fontWeight: FontWeight.bold)),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: AppColors.surfaceContainer,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(product, style: AppTypography.labelSm.copyWith(fontSize: 10)),
                                        ),
                                      ],
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.secondary.withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.check_circle, size: 10, color: AppColors.secondary),
                                          const SizedBox(width: 3),
                                          Text(
                                            status,
                                            style: AppTypography.labelSm.copyWith(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.secondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Qty: $qty ${isCrypto ? 'Lot(s)' : 'Shares'}',
                                      style: AppTypography.bodyMd,
                                    ),
                                    Text(
                                      '$curr${totalVal.toStringAsFixed(2)}',
                                      style: AppTypography.numericTable.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'Fill: $curr${avgPrice.toStringAsFixed(2)} • ${o['orderType'] ?? 'MARKET'}',
                                      style: AppTypography.labelSm.copyWith(color: AppColors.outline),
                                    ),
                                    Text(
                                      o['id'] != null ? '${o['id']}' : 'Paper Execution',
                                      style: AppTypography.labelSm.copyWith(fontSize: 9, color: AppColors.outline),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (err, _) => Center(child: Text(err.toString(), style: AppTypography.bodyMd)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  ),
);
  }

  void _showInstrumentPickerSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        String searchQuery = '';
        return StatefulBuilder(
          builder: (context, setModalState) => Consumer(
            builder: (context, ref, _) {
              final marketsAsync = ref.watch(marketOverviewProvider);

              final screenHeight = MediaQuery.of(context).size.height;
              final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
              final maxAllowedHeight = (screenHeight * 0.85 - keyboardInset).clamp(200.0, screenHeight);

              return SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 10,
                    bottom: keyboardInset + 16,
                  ),
                  child: SizedBox(
                    height: (screenHeight * 0.65).clamp(180.0, maxAllowedHeight),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      SheetHeader(title: 'Select Instrument', onClose: () => Navigator.of(ctx).pop()),
                      const SizedBox(height: 8),
                      TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search stock, crypto, commodity...',
                          prefixIcon: Icon(Icons.search, size: 20, color: AppColors.outline),
                          fillColor: AppColors.surfaceHigh,
                        ),
                        onChanged: (val) {
                          setModalState(() {
                            searchQuery = val.trim().toLowerCase();
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: marketsAsync.when(
                          data: (instruments) {
                            final rawQ = searchQuery.toLowerCase().trim();
                            final normQ = rawQ.replaceAll('adhani', 'adani');
                            final filtered = instruments.where((inst) {
                              if (rawQ.isEmpty) return true;
                              final sym = inst.symbol.toLowerCase();
                              final nm = inst.name.toLowerCase();
                              return sym.contains(rawQ) || nm.contains(rawQ) || sym.contains(normQ) || nm.contains(normQ);
                            }).toList();

                            if (filtered.isEmpty) {
                              return Center(
                                child: Text('No instruments matching "$searchQuery"', style: AppTypography.bodyMd),
                              );
                            }

                            return ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final inst = filtered[index];
                                final currency = inst.category == 'US' || inst.category == 'CRYPTO' ? '\$' : '₹';

                                return GroupedRow(
                                  index: index,
                                  count: filtered.length,
                                  color: AppColors.surfaceHigh,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                                    onTap: () {
                                      ref.read(selectedTradeInstrumentProvider.notifier).state = inst;
                                      final isCrypto = inst.category == 'CRYPTO' || inst.symbol.contains('/');
                                      final isIndexOrCommodity = inst.category == 'INDEX' || inst.category == 'COMMODITY' || inst.exchange == 'MCX' || inst.lotSize > 1;
                                      final isMF = inst.category == 'MUTUAL_FUND' || inst.exchange == 'AMFI';
                                      setState(() {
                                        _customPrice = null;
                                        if (isCrypto) {
                                          _quantity = 0.1;
                                        } else if (isIndexOrCommodity) {
                                          _quantity = inst.lotSize.toDouble();
                                        } else if (isMF) {
                                          _quantity = (500.0 / (inst.price > 0 ? inst.price : 100.0)).ceilToDouble();
                                        } else {
                                          _quantity = 10.0;
                                        }
                                      });
                                      Navigator.of(ctx).pop();
                                    },
                                    title: Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            inst.symbol,
                                            style: AppTypography.headlineSm,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: AppColors.surfaceHighest,
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(inst.exchange, style: AppTypography.labelSm.copyWith(fontSize: 9, color: AppColors.outline)),
                                        ),
                                      ],
                                    ),
                                    subtitle: Text(inst.name, style: AppTypography.bodyMd.copyWith(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                                    trailing: InstrumentPriceColumn(
                                      price: inst.price,
                                      change: inst.change,
                                      changePercent: inst.changePercent,
                                      currency: currency,
                                      isCrypto: inst.category == 'CRYPTO' || inst.symbol.contains('/'),
                                      minWidth: 70,
                                      showChangeNominal: false,
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                          loading: () => const Center(child: CircularProgressIndicator()),
                          error: (err, _) => Center(child: Text(err.toString(), style: AppTypography.bodyMd)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedTradeInstrumentProvider, (_, next) {
      ref.read(liveQuotesProvider.notifier).trackSymbol(next.symbol);
    });
    final instrument = ref.watch(selectedTradeInstrumentProvider);
    final interval = ref.watch(selectedCandleIntervalProvider);
    final range = ref.watch(selectedHistoryRangeProvider);
    final candlesAsync = ref.watch(candlesProvider(CandleQuery(symbol: instrument.symbol, interval: interval, range: range)));
    final portfolioAsync = ref.watch(portfolioProvider);

    final isDemo = ref.watch(authProvider).isDemoMode;
    final availableCash = portfolioAsync.valueOrNull?.availableCash ?? 1000000.0;
    final liveQuote = ref.watch(liveQuoteForSymbolProvider(instrument.symbol));
    final ltp = (liveQuote != null && liveQuote.price > 0)
        ? liveQuote.price
        : ((candlesAsync.valueOrNull?.isNotEmpty ?? false)
            ? candlesAsync.valueOrNull!.last.close
            : instrument.price);
    final currency = instrument.category == 'US' || instrument.category == 'CRYPTO' ? '\$' : '₹';
    final priceToUse = _customPrice ?? ltp;
    final requiredMargin = _getRequiredMargin(ltp);
    final taxes = _getTaxes(ltp);

    final activeHolding = portfolioAsync.valueOrNull?.holdings
        .where((h) => h.symbol.toUpperCase() == instrument.symbol.toUpperCase())
        .firstOrNull;
    final hasHolding = activeHolding != null && activeHolding.quantity > 0;
    final holdingInvested = hasHolding ? activeHolding.quantity * activeHolding.averageBuyPrice : 0.0;
    final holdingCurrent = hasHolding ? activeHolding.quantity * ltp : 0.0;
    final holdingPnl = hasHolding ? (holdingCurrent - holdingInvested) : 0.0;
    final holdingPnlPct = (hasHolding && holdingInvested > 0) ? (holdingPnl / holdingInvested) * 100 : 0.0;

    final isCrypto = instrument.category == 'CRYPTO' ||
        instrument.symbol.contains('/') ||
        ['BTC', 'ETH', 'SOL', 'DOGE', 'BNB'].any((c) => instrument.symbol.contains(c));
    final isMF = instrument.category == 'MUTUAL_FUND' ||
        instrument.exchange == 'AMFI' ||
        instrument.symbol.startsWith('MF_') ||
        instrument.symbol.contains('BLUECHIP') ||
        instrument.symbol.contains('TOP100');
    final isIndexOrCommodity = instrument.category == 'INDEX' ||
        instrument.category == 'COMMODITY' ||
        instrument.exchange == 'MCX' ||
        instrument.lotSize > 1;
    final lotSize = instrument.lotSize > 0 ? instrument.lotSize : 1;
    final change = liveQuote?.change ?? instrument.change;
    final changePercent = liveQuote?.changePercent ?? instrument.changePercent;
    final isUp = change >= 0;
    final totalOutlay = requiredMargin + _brokerage + taxes;
    final target = _targetPrice ?? (_isBuy ? priceToUse * 1.02 : priceToUse * 0.98);
    final stopLoss = _stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        toolbarHeight: LargeTitle.toolbarHeight,
        centerTitle: false,
        title: const LargeTitle('Trade'),
        actions: [
          IconButton(
            icon: const Icon(Icons.show_chart),
            tooltip: 'TradingView Pro Chart',
            onPressed: () => context.push('/tradingview-pro'),
          ),
          IconButton(
            icon: const Icon(Icons.search_rounded),
            tooltip: 'Change Instrument',
            onPressed: _showInstrumentPickerSheet,
          ),
          IconButton(
            icon: const Icon(Icons.receipt_long_outlined),
            tooltip: 'Orders & Positions',
            onPressed: _showOrderHistorySheet,
          ),
        ],
      ),
      bottomNavigationBar: _buildOrderBar(
        total: '$currency${totalOutlay.toStringAsFixed(2)}',
        onSubmit: () => _executeOrder(instrument.symbol, instrument.exchange, ltp),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Instrument and price; tapping the name changes the instrument
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _showInstrumentPickerSheet,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          SymbolAvatar(symbol: instrument.symbol, size: 44),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        instrument.symbol,
                                        style: AppTypography.headlineSm.copyWith(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Icon(Icons.expand_more_rounded, size: 18, color: AppColors.outline),
                                  ],
                                ),
                                Text(
                                  instrument.name,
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
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('$currency${ltp.toStringAsFixed(2)}', style: AppTypography.numericTicker),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${isUp ? '+' : ''}${change.toStringAsFixed(2)} (${changePercent.toStringAsFixed(2)}%)',
                          style: AppTypography.numericTable.copyWith(
                            color: isUp ? AppColors.secondary : AppColors.tertiary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Live P&L Position Ribbon (Upstox / Zerodha Style)
            if (hasHolding)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: (holdingPnl >= 0 ? AppColors.kiteGreen : AppColors.kiteRed).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(GroupedCard.radius),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Holding ${activeHolding.quantity} lots',
                            style: AppTypography.labelMd.copyWith(fontWeight: FontWeight.w700),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Avg $currency${activeHolding.averageBuyPrice.toStringAsFixed(2)} • Value $currency${holdingCurrent.toStringAsFixed(2)}',
                            style: AppTypography.bodyMd.copyWith(fontSize: 12),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${holdingPnl >= 0 ? '+' : ''}$currency${holdingPnl.toStringAsFixed(2)} (${holdingPnlPct.toStringAsFixed(2)}%)',
                          style: AppTypography.numericTable.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: holdingPnl >= 0 ? AppColors.kiteGreen : AppColors.kiteRed,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Candlestick Chart View
            CandlestickChartView(
              symbol: instrument.symbol,
              candles: candlesAsync.valueOrNull ?? [],
              currentPrice: ltp,
              currencySymbol: currency,
              isLoading: candlesAsync.isLoading && !candlesAsync.hasValue,
              errorMessage: candlesAsync.hasError && !candlesAsync.hasValue ? candlesAsync.error.toString() : null,
              selectedInterval: interval,
              onIntervalChanged: (newInterval) {
                ref.read(selectedCandleIntervalProvider.notifier).state = newInterval;
              },
              selectedRange: range,
              onRangeChanged: (newRange) {
                ref.read(selectedHistoryRangeProvider.notifier).state = newRange;
              },
              rangeNotice: ref.watch(candleRangeNoticeProvider(instrument.symbol)),
              status: liveQuote?.feedLabel ??
                  ((isDemo || instrument.isSimulated) ? 'SIMULATED' : 'LIVE'),
              onRetry: () => ref.refresh(candlesProvider(CandleQuery(symbol: instrument.symbol, interval: interval, range: range))),
              onOpenTradingView: () => context.push('/tradingview-pro'),
            ),
            const SizedBox(height: 16),

            SegmentedPicker<bool>(
              options: const {true: 'Buy', false: 'Sell'},
              selected: _isBuy,
              thumbColor: _isBuy ? AppColors.secondaryContainer : AppColors.tertiaryContainer,
              thumbTextColor: _isBuy ? AppColors.onSecondary : Colors.white,
              onChanged: (isBuy) => setState(() => _isBuy = isBuy),
            ),
            const SizedBox(height: 16),

            // How much, and at what price
            GroupedCard(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildStepperRow(
                    label: isCrypto
                        ? 'Amount'
                        : isMF
                            ? 'Units'
                            : 'Quantity',
                    detail: isCrypto
                        ? 'Fractions allowed'
                        : isMF
                            ? 'Min ₹100'
                            : isIndexOrCommodity
                                ? 'Lot size $lotSize'
                                : 'Shares',
                    value: _quantity == _quantity.roundToDouble()
                        ? _quantity.toInt().toString()
                        : _quantity.toStringAsFixed(3),
                    onDecrease: () {
                      if (isCrypto) {
                        if (_quantity > 0.06) setState(() => _quantity = math.max(0.01, double.parse((_quantity - 0.05).toStringAsFixed(3))));
                      } else if (isIndexOrCommodity) {
                        if (_quantity > lotSize) setState(() => _quantity -= lotSize);
                      } else if (isMF) {
                        if (_quantity > 5) setState(() => _quantity -= 5);
                      } else {
                        if (_quantity > 1) setState(() => _quantity -= 1);
                      }
                    },
                    onIncrease: () {
                      if (isCrypto) {
                        setState(() => _quantity = double.parse((_quantity + 0.05).toStringAsFixed(3)));
                      } else if (isIndexOrCommodity) {
                        setState(() => _quantity += lotSize);
                      } else if (isMF) {
                        setState(() => _quantity += 5);
                      } else {
                        setState(() => _quantity += 1);
                      }
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: isCrypto
                          ? [0.01, 0.05, 0.1, 0.5, 1.0].map((val) {
                              return ActionChip(
                                label: Text('+$val', style: AppTypography.labelMd),
                                backgroundColor: AppColors.surfaceHigh,
                                onPressed: () => setState(() => _quantity = double.parse((_quantity + val).toStringAsFixed(3))),
                              );
                            }).toList()
                          : isIndexOrCommodity
                              ? [1, 2, 5, 10].map((multiplier) {
                                  return ActionChip(
                                    label: Text('+$multiplier Lot${multiplier > 1 ? 's' : ''}', style: AppTypography.labelMd),
                                    backgroundColor: AppColors.surfaceHigh,
                                    onPressed: () => setState(() => _quantity += (multiplier * lotSize)),
                                  );
                                }).toList()
                              : isMF
                                  ? [100, 500, 1000, 2500].map((amount) {
                                      return ActionChip(
                                        label: Text('₹$amount', style: AppTypography.labelMd),
                                        backgroundColor: AppColors.surfaceHigh,
                                        onPressed: () {
                                          final units = (amount / (ltp > 0 ? ltp : 100.0)).ceilToDouble();
                                          setState(() => _quantity = math.max(1.0, units));
                                        },
                                      );
                                    }).toList()
                                  : [10, 25, 50, 100].map((qty) {
                                      return ActionChip(
                                        label: Text('+$qty', style: AppTypography.labelMd),
                                        backgroundColor: AppColors.surfaceHigh,
                                        onPressed: () => setState(() => _quantity += qty),
                                      );
                                    }).toList(),
                    ),
                  ),
                  if (_orderType != 'MARKET') ...[
                    const Divider(indent: 16),
                    _buildStepperRow(
                      label: 'Limit Price',
                      value: '$currency${priceToUse.toStringAsFixed(2)}',
                      onDecrease: () => setState(() => _customPrice = priceToUse - 0.50),
                      onIncrease: () => setState(() => _customPrice = priceToUse + 0.50),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            _buildSectionLabel('Order Type'),
            SegmentedPicker<String>(
              options: const {'MARKET': 'Market', 'LIMIT': 'Limit', 'SL': 'SL', 'SL_M': 'SL-M'},
              selected: _orderType,
              onChanged: (type) => setState(() => _orderType = type),
            ),
            const SizedBox(height: 20),

            _buildSectionLabel('Product'),
            SegmentedPicker<String>(
              options: const {'CNC': 'Delivery (CNC)', 'MIS': 'Intraday (MIS)', 'NRML': 'Options (NRML)'},
              selected: _product,
              onChanged: (product) => setState(() => _product = product),
            ),
            _buildFootnote(switch (_product) {
              'MIS' => '5x leverage, for positions you close the same day.',
              'NRML' => 'Call and put option contracts.',
              _ => 'Paid in full, with no leverage. Hold as long as you like.',
            }),
            if (_product == 'NRML' || instrument.category == 'INDEX') ...[
              const SizedBox(height: 12),
              GroupedCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Options Contract', style: AppTypography.headlineSm),
                    Text('Weekly expiry', style: AppTypography.bodyMd.copyWith(color: AppColors.outline)),
                    const SizedBox(height: 12),
                    SegmentedPicker<String>(
                      options: const {'CE': 'Call (CE)', 'PE': 'Put (PE)'},
                      selected: _optionType,
                      trackColor: AppColors.surfaceHigh,
                      onChanged: (type) => setState(() => _optionType = type),
                    ),
                    const SizedBox(height: 14),
                    Text('Strike price', style: AppTypography.bodyMd.copyWith(color: AppColors.outline)),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [-100, -50, 0, 50, 100].map((offset) {
                          final strike = ((ltp + offset) / 50).round() * 50.0;
                          final atTheMoney = (ltp / 50).round() * 50.0;
                          final isSelected = (_selectedStrike ?? atTheMoney) == strike;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('${strike.toInt()}${offset == 0 ? ' ATM' : ''}'),
                              labelStyle: AppTypography.labelMd.copyWith(
                                color: isSelected ? AppColors.onPrimary : AppColors.onSurfaceVariant,
                              ),
                              backgroundColor: AppColors.surfaceHigh,
                              selected: isSelected,
                              onSelected: (_) => setState(() => _selectedStrike = strike),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),

            _buildSectionLabel('Order Variety'),
            SegmentedPicker<String>(
              options: const {'REGULAR': 'Regular', 'COVER': 'Cover (CO)', 'BRACKET': 'Bracket (BO)'},
              selected: _orderVariety,
              onChanged: (variety) => setState(() {
                _orderVariety = variety;
                if (variety == 'BRACKET') {
                  _targetPrice ??= _isBuy ? (priceToUse * 1.02) : (priceToUse * 0.98);
                }
                if (variety != 'REGULAR') {
                  _stopLossPrice ??= _isBuy ? (priceToUse * 0.98) : (priceToUse * 1.02);
                }
              }),
            ),
            _buildFootnote(switch (_orderVariety) {
              'COVER' => 'Always protected by a stop-loss.',
              'BRACKET' => 'A target and a stop-loss. When one fills, the other is cancelled.',
              _ => 'A single order with nothing attached.',
            }),
            if (_orderVariety == 'COVER') ...[
              const SizedBox(height: 12),
              GroupedCard(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: _buildStepperRow(
                  label: 'Cover Stop-Loss Trigger',
                  value: '$currency${stopLoss.toStringAsFixed(2)}',
                  color: AppColors.tertiary,
                  onDecrease: () => setState(() => _stopLossPrice = stopLoss - 1.0),
                  onIncrease: () => setState(() => _stopLossPrice = stopLoss + 1.0),
                ),
              ),
            ],
            if (_orderVariety == 'BRACKET') ...[
              const SizedBox(height: 12),
              GroupedCard(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  children: [
                    _buildStepperRow(
                      label: 'Target Profit Price',
                      value: '$currency${target.toStringAsFixed(2)}',
                      color: AppColors.secondary,
                      onDecrease: () => setState(() => _targetPrice = target - 1.0),
                      onIncrease: () => setState(() => _targetPrice = target + 1.0),
                    ),
                    const Divider(indent: 16),
                    _buildStepperRow(
                      label: 'Stop-Loss Trigger Price',
                      value: '$currency${stopLoss.toStringAsFixed(2)}',
                      color: AppColors.tertiary,
                      onDecrease: () => setState(() => _stopLossPrice = stopLoss - 1.0),
                      onIncrease: () => setState(() => _stopLossPrice = stopLoss + 1.0),
                    ),
                    const Divider(indent: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(
                        children: [
                          Expanded(child: Text('Trailing Stop-Loss', style: AppTypography.bodyLg)),
                          const SizedBox(width: 12),
                          CupertinoSwitch(
                            value: _enableTrailing,
                            activeTrackColor: AppColors.secondary,
                            onChanged: (val) => setState(() => _enableTrailing = val),
                          ),
                        ],
                      ),
                    ),
                    if (_enableTrailing) ...[
                      const Divider(indent: 16),
                      _buildStepperRow(
                        label: 'Trailing Step',
                        value: '₹${(_trailingStopLoss ?? 2.0).toStringAsFixed(1)}',
                        onDecrease: () {
                          final current = _trailingStopLoss ?? 2.0;
                          if (current > 0.5) setState(() => _trailingStopLoss = current - 0.5);
                        },
                        onIncrease: () => setState(() => _trailingStopLoss = (_trailingStopLoss ?? 2.0) + 0.5),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),

            _buildSectionLabel('Estimated Cost'),
            GroupedCard(
              child: Column(
                children: [
                  _buildAuditRow('Required Margin', '$currency${requiredMargin.toStringAsFixed(2)}'),
                  const SizedBox(height: 10),
                  _buildAuditRow('Simulated Brokerage', '$currency${_brokerage.toStringAsFixed(2)}'),
                  const SizedBox(height: 10),
                  _buildAuditRow('Simulated STT & Charges', '$currency${taxes.toStringAsFixed(2)}'),
                  const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider()),
                  _buildAuditRow('Total', '$currency${totalOutlay.toStringAsFixed(2)}', isTotal: true),
                  const SizedBox(height: 10),
                  _buildAuditRow('Available Virtual Margin', '$currency${availableCash.toStringAsFixed(2)}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(text, style: AppTypography.headlineSm),
    );
  }

  /// Explains the choice made in the control above it.
  Widget _buildFootnote(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(text, style: AppTypography.bodyMd.copyWith(color: AppColors.outline)),
    );
  }

  Widget _buildStepperRow({
    required String label,
    required String value,
    required VoidCallback onDecrease,
    required VoidCallback onIncrease,
    String? detail,
    Color color = AppColors.onSurface,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppTypography.bodyLg, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (detail != null)
                  Text(
                    detail,
                    style: AppTypography.bodyMd.copyWith(color: AppColors.outline),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Decrease',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(backgroundColor: AppColors.surfaceHigh),
                  icon: const Icon(Icons.remove, size: 20, color: AppColors.primary),
                  onPressed: onDecrease,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(value, style: AppTypography.numericTicker.copyWith(color: color)),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Increase',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(backgroundColor: AppColors.surfaceHigh),
                  icon: const Icon(Icons.add, size: 20, color: AppColors.primary),
                  onPressed: onIncrease,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Keeps the cost and the submit button in reach however far the ticket is scrolled.
  Widget _buildOrderBar({required String total, required VoidCallback onSubmit}) {
    final textColor = _isBuy ? AppColors.onSecondary : Colors.white;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.borderSubtle, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total', style: AppTypography.labelSm, maxLines: 1, overflow: TextOverflow.ellipsis),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(total, style: AppTypography.numericSubhead),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _isBuy ? AppColors.secondaryContainer : AppColors.tertiaryContainer,
                      foregroundColor: textColor,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _isSubmitting ? null : onSubmit,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
                          )
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _isBuy ? 'Place Simulated BUY Order' : 'Place Simulated SELL Order',
                              style: AppTypography.headlineSm.copyWith(
                                color: textColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuditRow(String label, String value, {bool isTotal = false}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTypography.bodyMd.copyWith(
              color: isTotal ? AppColors.onSurface : AppColors.outline,
              fontWeight: isTotal ? FontWeight.w600 : FontWeight.w400,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: AppTypography.numericTable.copyWith(
                fontSize: isTotal ? 16 : 14,
                fontWeight: isTotal ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
