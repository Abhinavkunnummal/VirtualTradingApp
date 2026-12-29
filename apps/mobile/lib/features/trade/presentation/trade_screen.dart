import 'dart:math' as math;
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
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Simulated Order Book', style: AppTypography.headlineSm),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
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
                              color: AppColors.surfaceLowest,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: (isBuy ? AppColors.secondary : AppColors.tertiary).withOpacity(0.3),
                              ),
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
                    top: 16,
                    bottom: keyboardInset + 16,
                  ),
                  child: SizedBox(
                    height: (screenHeight * 0.65).clamp(180.0, maxAllowedHeight),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Select Instrument', style: AppTypography.headlineSm),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        decoration: InputDecoration(
                          hintText: 'Search stock, crypto, commodity...',
                          prefixIcon: const Icon(Icons.search, size: 20, color: AppColors.outline),
                          filled: true,
                          fillColor: AppColors.surfaceLowest,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: AppColors.borderSubtle),
                          ),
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

                            return ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (context, index) {
                                final inst = filtered[index];
                                final currency = inst.category == 'US' || inst.category == 'CRYPTO' ? '\$' : '₹';

                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                                  tileColor: AppColors.surfaceLowest,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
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
                                      Text(inst.symbol, style: AppTypography.headlineSm.copyWith(fontSize: 14)),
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

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Order Ticket & Execution', style: AppTypography.headlineSm),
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
                  borderRadius: BorderRadius.circular(18),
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

            // Buy / Sell Toggle
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  _buildSideButton(
                    label: 'BUY (LONG)',
                    isSelected: _isBuy,
                    fill: AppColors.secondaryContainer,
                    selectedText: AppColors.onSecondary,
                    onTap: () => setState(() => _isBuy = true),
                  ),
                  _buildSideButton(
                    label: 'SELL (SHORT)',
                    isSelected: !_isBuy,
                    fill: AppColors.tertiaryContainer,
                    selectedText: Colors.white,
                    onTap: () => setState(() => _isBuy = false),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Product Selection (CNC vs MIS)
            _buildSectionLabel('Product Execution'),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Delivery (CNC)',
                    subtitle: 'Full Cash • 1x',
                    isSelected: _product == 'CNC',
                    onTap: () => setState(() => _product = 'CNC'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Intraday (MIS)',
                    subtitle: '5x Leverage • Today',
                    isSelected: _product == 'MIS',
                    onTap: () => setState(() => _product = 'MIS'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Options (NRML)',
                    subtitle: 'CE/PE • F&O',
                    isSelected: _product == 'NRML',
                    onTap: () => setState(() => _product = 'NRML'),
                  ),
                ),
              ],
            ),
            if (_product == 'NRML' || instrument.category == 'INDEX') ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.primaryBrand.withOpacity(0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Options Contract (F&O)', style: AppTypography.labelSm.copyWith(color: AppColors.primary, fontWeight: FontWeight.bold)),
                        Text('Weekly Expiry', style: AppTypography.labelSm.copyWith(color: AppColors.outline, fontSize: 10)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => setState(() => _optionType = 'CE'),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _optionType == 'CE' ? AppColors.secondary.withOpacity(0.2) : AppColors.surfaceLowest,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _optionType == 'CE' ? AppColors.secondary : AppColors.borderSubtle),
                              ),
                              alignment: Alignment.center,
                              child: Text('CALL (CE)', style: AppTypography.labelSm.copyWith(color: _optionType == 'CE' ? AppColors.secondary : AppColors.outline, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: () => setState(() => _optionType = 'PE'),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _optionType == 'PE' ? AppColors.tertiary.withOpacity(0.2) : AppColors.surfaceLowest,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _optionType == 'PE' ? AppColors.tertiary : AppColors.borderSubtle),
                              ),
                              alignment: Alignment.center,
                              child: Text('PUT (PE)', style: AppTypography.labelSm.copyWith(color: _optionType == 'PE' ? AppColors.tertiary : AppColors.outline, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('Select Strike Price', style: AppTypography.labelSm.copyWith(fontSize: 11)),
                    const SizedBox(height: 4),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [-100, -50, 0, 50, 100].map((offset) {
                          final strike = ((ltp + offset) / 50).round() * 50.0;
                          final isAtm = offset == 0;
                          final isSelected = (_selectedStrike ?? (((ltp) / 50).round() * 50.0)) == strike;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InkWell(
                              onTap: () => setState(() => _selectedStrike = strike),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: isSelected ? AppColors.primaryBrand.withOpacity(0.2) : AppColors.surfaceLowest,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: isSelected ? AppColors.primaryBrand : AppColors.borderSubtle),
                                ),
                                child: Text(
                                  '${strike.toInt()} ${isAtm ? '(ATM)' : ''}',
                                  style: AppTypography.labelSm.copyWith(
                                    fontSize: 11,
                                    color: isSelected ? AppColors.primary : AppColors.onSurface,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),

            // Execution Mode (Market, Limit, SL, SL-M)
            _buildSectionLabel('Execution Mode'),
            const SizedBox(height: 6),
            Row(
              children: ['MARKET', 'LIMIT', 'SL', 'SL_M'].map((type) {
                final isSelected = _orderType == type;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: InkWell(
                      onTap: () => setState(() => _orderType = type),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: isSelected ? AppColors.primaryBrand : AppColors.surfaceContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          type,
                          style: AppTypography.labelSm.copyWith(
                            color: isSelected ? AppColors.onPrimary : AppColors.onSurfaceVariant,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),

            // Order Variety (Regular, Cover, Bracket)
            _buildSectionLabel('Order Variety'),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Regular',
                    subtitle: 'Single Leg Order',
                    isSelected: _orderVariety == 'REGULAR',
                    onTap: () => setState(() => _orderVariety = 'REGULAR'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Cover (CO)',
                    subtitle: 'Mandatory SL Protection',
                    isSelected: _orderVariety == 'COVER',
                    onTap: () => setState(() {
                      _orderVariety = 'COVER';
                      _stopLossPrice ??= _isBuy ? (priceToUse * 0.98) : (priceToUse * 1.02);
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildChoiceCard(
                    title: 'Bracket (BO)',
                    subtitle: 'Target + SL + OCO',
                    isSelected: _orderVariety == 'BRACKET',
                    onTap: () => setState(() {
                      _orderVariety = 'BRACKET';
                      _targetPrice ??= _isBuy ? (priceToUse * 1.02) : (priceToUse * 0.98);
                      _stopLossPrice ??= _isBuy ? (priceToUse * 0.98) : (priceToUse * 1.02);
                    }),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Quantity Stepper
            _buildSectionLabel(
              isCrypto
                  ? 'Amount (Fractional allowed)'
                  : isMF
                      ? 'Units (Mutual Fund Min ₹100)'
                      : isIndexOrCommodity
                          ? 'Quantity (Lot Size: $lotSize)'
                          : 'Shares (Quantity)',
            ),
            const SizedBox(height: 6),
            _buildStepper(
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
            const SizedBox(height: 6),
            // Quick Quantity Chips
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: isCrypto
                  ? [0.01, 0.05, 0.1, 0.5, 1.0].map((val) {
                      return ActionChip(
                        label: Text('+$val', style: AppTypography.labelSm.copyWith(fontSize: 10)),
                        backgroundColor: AppColors.surfaceContainer,
                        onPressed: () => setState(() => _quantity = double.parse((_quantity + val).toStringAsFixed(3))),
                      );
                    }).toList()
                  : isIndexOrCommodity
                      ? [1, 2, 5, 10].map((multiplier) {
                          return ActionChip(
                            label: Text('+$multiplier Lot${multiplier > 1 ? 's' : ''}', style: AppTypography.labelSm.copyWith(fontSize: 10)),
                            backgroundColor: AppColors.surfaceContainer,
                            onPressed: () => setState(() => _quantity += (multiplier * lotSize)),
                          );
                        }).toList()
                      : isMF
                          ? [100, 500, 1000, 2500].map((amount) {
                              return ActionChip(
                                label: Text('₹$amount', style: AppTypography.labelSm.copyWith(fontSize: 10)),
                                backgroundColor: AppColors.surfaceContainer,
                                onPressed: () {
                                  final units = (amount / (ltp > 0 ? ltp : 100.0)).ceilToDouble();
                                  setState(() => _quantity = math.max(1.0, units));
                                },
                              );
                            }).toList()
                          : [10, 25, 50, 100].map((qty) {
                              return ActionChip(
                                label: Text('+$qty', style: AppTypography.labelSm.copyWith(fontSize: 10)),
                                backgroundColor: AppColors.surfaceContainer,
                                onPressed: () => setState(() => _quantity += qty),
                              );
                            }).toList(),
            ),
            const SizedBox(height: 16),

            // Limit Price (if not market)
            if (_orderType != 'MARKET') ...[
              _buildSectionLabel('Limit Price ($currency)'),
              const SizedBox(height: 6),
              _buildStepper(
                value: '$currency${priceToUse.toStringAsFixed(2)}',
                onDecrease: () => setState(() => _customPrice = priceToUse - 0.50),
                onIncrease: () => setState(() => _customPrice = priceToUse + 0.50),
              ),
              const SizedBox(height: 16),
            ],

            // Cover Order Stop-Loss Input
            if (_orderVariety == 'COVER') ...[
              _buildSectionLabel('Cover Stop-Loss Trigger ($currency)'),
              const SizedBox(height: 6),
              _buildStepper(
                value: '$currency${(_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)).toStringAsFixed(2)}',
                color: AppColors.tertiary,
                onDecrease: () => setState(() => _stopLossPrice = (_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)) - 1.0),
                onIncrease: () => setState(() => _stopLossPrice = (_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)) + 1.0),
              ),
              const SizedBox(height: 16),
            ],

            // Bracket Order Target & Stop-Loss Inputs
            if (_orderVariety == 'BRACKET') ...[
              _buildSectionLabel('Target Profit Price ($currency)'),
              const SizedBox(height: 6),
              _buildStepper(
                value: '$currency${(_targetPrice ?? (_isBuy ? priceToUse * 1.02 : priceToUse * 0.98)).toStringAsFixed(2)}',
                color: AppColors.secondary,
                onDecrease: () => setState(() => _targetPrice = (_targetPrice ?? (_isBuy ? priceToUse * 1.02 : priceToUse * 0.98)) - 1.0),
                onIncrease: () => setState(() => _targetPrice = (_targetPrice ?? (_isBuy ? priceToUse * 1.02 : priceToUse * 0.98)) + 1.0),
              ),
              const SizedBox(height: 12),

              _buildSectionLabel('Stop-Loss Trigger Price ($currency)'),
              const SizedBox(height: 6),
              _buildStepper(
                value: '$currency${(_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)).toStringAsFixed(2)}',
                color: AppColors.tertiary,
                onDecrease: () => setState(() => _stopLossPrice = (_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)) - 1.0),
                onIncrease: () => setState(() => _stopLossPrice = (_stopLossPrice ?? (_isBuy ? priceToUse * 0.98 : priceToUse * 1.02)) + 1.0),
              ),
              const SizedBox(height: 12),

              // Trailing Stop-Loss Toggle & Step
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Trailing Stop-Loss', style: AppTypography.labelMd),
                        Switch(
                          value: _enableTrailing,
                          activeColor: AppColors.primaryBrand,
                          onChanged: (val) => setState(() => _enableTrailing = val),
                        ),
                      ],
                    ),
                    if (_enableTrailing) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Trailing Step (₹)', style: AppTypography.labelSm),
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.remove, size: 18),
                                onPressed: () {
                                  final current = _trailingStopLoss ?? 2.0;
                                  if (current > 0.5) setState(() => _trailingStopLoss = current - 0.5);
                                },
                              ),
                              Text('₹${(_trailingStopLoss ?? 2.0).toStringAsFixed(1)}', style: AppTypography.numericTable),
                              IconButton(
                                icon: const Icon(Icons.add, size: 18),
                                onPressed: () {
                                  final current = _trailingStopLoss ?? 2.0;
                                  setState(() => _trailingStopLoss = current + 0.5);
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Margin & Charges Breakdown Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  _buildAuditRow('Required Margin', '$currency${requiredMargin.toStringAsFixed(2)}', isBold: true),
                  const SizedBox(height: 6),
                  _buildAuditRow('Available Virtual Margin', '$currency${availableCash.toStringAsFixed(2)}'),
                  const SizedBox(height: 6),
                  _buildAuditRow('Simulated Brokerage', '$currency${_brokerage.toStringAsFixed(2)}'),
                  const SizedBox(height: 6),
                  _buildAuditRow('Simulated STT & Charges', '$currency${taxes.toStringAsFixed(2)}'),
                  const Divider(color: AppColors.borderSubtle, height: 16),
                  _buildAuditRow(
                    'Total Simulated Outlay',
                    '$currency${totalOutlay.toStringAsFixed(2)}',
                    isPrimary: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionLabel(String text) {
    return Text(text, style: AppTypography.labelMd.copyWith(color: AppColors.onSurfaceVariant));
  }

  Widget _buildSideButton({
    required String label,
    required bool isSelected,
    required Color fill,
    required Color selectedText,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: isSelected ? fill : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: AppTypography.headlineSm.copyWith(
                fontSize: 14,
                color: isSelected ? selectedText : AppColors.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepper({
    required String value,
    required VoidCallback onDecrease,
    required VoidCallback onIncrease,
    Color color = AppColors.onSurface,
  }) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Decrease',
            style: IconButton.styleFrom(backgroundColor: AppColors.surfaceHigh),
            icon: const Icon(Icons.remove, color: AppColors.onSurface),
            onPressed: onDecrease,
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: AppTypography.numericTicker.copyWith(color: color)),
            ),
          ),
          IconButton(
            tooltip: 'Increase',
            style: IconButton.styleFrom(backgroundColor: AppColors.surfaceHigh),
            icon: const Icon(Icons.add, color: AppColors.onSurface),
            onPressed: onIncrease,
          ),
        ],
      ),
    );
  }

  /// Keeps the cost and the submit button in reach however far the ticket is scrolled.
  Widget _buildOrderBar({required String total, required VoidCallback onSubmit}) {
    final textColor = _isBuy ? AppColors.onSecondary : Colors.white;
    return Material(
      color: AppColors.surfaceLow,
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

  Widget _buildChoiceCard({
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryBrand.withOpacity(0.24) : AppColors.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? AppColors.primaryBrand : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: AppTypography.headlineSm.copyWith(
                fontSize: 13,
                height: 1.3,
                color: isSelected ? AppColors.onPrimaryContainer : AppColors.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(subtitle, style: AppTypography.labelSm.copyWith(fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Widget _buildAuditRow(String label, String value, {bool isBold = false, bool isPrimary = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTypography.labelSm.copyWith(color: AppColors.outline),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: AppTypography.numericTable.copyWith(
            fontWeight: isBold || isPrimary ? FontWeight.bold : FontWeight.w500,
            color: isPrimary ? AppColors.primary : AppColors.onSurface,
          ),
        ),
      ],
    );
  }
}
