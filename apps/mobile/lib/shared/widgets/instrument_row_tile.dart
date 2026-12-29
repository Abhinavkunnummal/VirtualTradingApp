import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_surface.dart';
import 'mini_sparkline.dart';
import 'instrument_price_column.dart';

/// Standard financial instrument row tile used across Markets, Search, and Watchlist
class InstrumentRowTile extends StatelessWidget {
  final String symbol;
  final String name;
  final String exchange;
  final String category;
  final double price;
  final double change;
  final double changePercent;
  final int lotSize;
  final double tickSize;
  final String currency;
  final VoidCallback onTap;
  final VoidCallback? onTradeTap;
  final bool showSparkline;
  final bool showTradeButton;

  /// Lot size and tick size, useful when choosing what to trade.
  final bool showContractDetails;
  final Key? tradeButtonKey;

  const InstrumentRowTile({
    super.key,
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.category,
    required this.price,
    required this.change,
    required this.changePercent,
    this.lotSize = 1,
    this.tickSize = 0.05,
    this.currency = '₹',
    required this.onTap,
    this.onTradeTap,
    this.showSparkline = true,
    this.showTradeButton = true,
    this.showContractDetails = true,
    this.tradeButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    final isCrypto = category == 'CRYPTO' || exchange == 'CRYPTO' || symbol.contains('/');
    final isPos = change > 0.0001;
    final isNeg = change < -0.0001;
    final isFlat = !isPos && !isNeg;

    return Material(
      color: AppColors.surfaceContainer,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SymbolAvatar(symbol: symbol),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      symbol,
                      style: AppTypography.headlineSm.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 1),
                    Text(
                      name,
                      style: AppTypography.bodyMd.copyWith(fontSize: 12, color: AppColors.outline),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _Tag(label: exchange, color: AppColors.onSurfaceVariant),
                        if (category == 'ETF') const _Tag(label: 'ETF', color: AppColors.primary),
                        if (category == 'IPO') const _Tag(label: 'IPO', color: AppColors.warning),
                        if (showContractDetails) ...[
                          Text('Lot: $lotSize', style: AppTypography.labelSm.copyWith(fontWeight: FontWeight.w500)),
                          Text(
                            'Tick: $currency$tickSize',
                            style: AppTypography.labelSm.copyWith(fontWeight: FontWeight.w500),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (showSparkline) ...[
                const SizedBox(width: 4),
                Flexible(
                  flex: 2,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: MiniSparkline(isPositive: isPos, isFlat: isFlat, width: 36.0, height: 18.0),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ] else
                const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  InstrumentPriceColumn(
                    price: price,
                    change: change,
                    changePercent: changePercent,
                    currency: currency,
                    isCrypto: isCrypto,
                    minWidth: 70.0,
                  ),
                  if (showTradeButton && onTradeTap != null) ...[
                    const SizedBox(height: 6),
                    InkWell(
                      key: tradeButtonKey ?? ValueKey('trade_btn_$symbol'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        onTradeTap!();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.primaryBrand.withOpacity(0.24),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'TRADE',
                          style: AppTypography.labelSm.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;

  const _Tag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: AppTypography.labelSm.copyWith(fontSize: 10, color: color)),
    );
  }
}
