import 'package:flutter_test/flutter_test.dart';
import 'package:tradeverse_mobile/core/network/live_ticker_service.dart';

void main() {
  test('feed badge separates a closed market from a delayed feed', () {
    String? label(String? status) =>
        LiveQuote.fromJson({'symbol': 'RELIANCE', 'price': 1228.8, 'status': status}).feedLabel;

    expect(label('LIVE'), 'LIVE');
    expect(label('DELAYED'), 'DELAYED');
    expect(label('CLOSED'), 'MARKET CLOSED');
    expect(label('SIMULATED'), 'SIMULATED');
    expect(label(null), isNull);
  });
}
