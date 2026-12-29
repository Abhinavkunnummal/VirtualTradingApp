import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show ValueNotifier, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:tradeverse_mobile/core/constants/api_constants.dart';
import 'package:tradeverse_mobile/core/network/api_client.dart';
import 'package:tradeverse_mobile/features/auth/presentation/providers/auth_provider.dart';

class LiveQuote {
  final String symbol;
  final double price;
  final double change;
  final double changePercent;
  final double high;
  final double low;
  final double volume;
  final DateTime timestamp;
  final String status;

  /// Text for the feed badge, or null when the server has not said.
  String? get feedLabel => switch (status) {
        'LIVE' => 'LIVE',
        'DELAYED' => 'DELAYED',
        'CLOSED' => 'MARKET CLOSED',
        'SIMULATED' => 'SIMULATED',
        _ => null,
      };

  const LiveQuote({
    required this.symbol,
    required this.price,
    required this.change,
    required this.changePercent,
    required this.high,
    required this.low,
    required this.volume,
    required this.timestamp,
    this.status = 'UNKNOWN',
  });

  factory LiveQuote.fromJson(Map<String, dynamic> json) {
    return LiveQuote(
      symbol: (json['symbol'] as String? ?? '').toUpperCase(),
      price: (json['price'] as num?)?.toDouble() ?? 0.0,
      change: (json['change'] as num?)?.toDouble() ?? 0.0,
      changePercent: (json['changePercent'] as num?)?.toDouble() ?? 0.0,
      high: (json['high'] as num?)?.toDouble() ?? 0.0,
      low: (json['low'] as num?)?.toDouble() ?? 0.0,
      volume: (json['volume'] as num?)?.toDouble() ?? 0.0,
      timestamp: json['timestamp'] != null
          ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
          : DateTime.now(),
      status: (json['status'] as String? ?? 'UNKNOWN').toUpperCase(),
    );
  }
}

final liveQuotesProvider =
    StateNotifierProvider<LiveQuotesNotifier, Map<String, LiveQuote>>((ref) {
  final apiClient = ref.watch(apiClientProvider);
  return LiveQuotesNotifier(apiClient: apiClient);
});

final liveQuoteForSymbolProvider =
    Provider.family<LiveQuote?, String>((ref, symbol) {
  final quotes = ref.watch(liveQuotesProvider);
  return quotes[symbol.toUpperCase()];
});

class LiveQuotesNotifier extends StateNotifier<Map<String, LiveQuote>> {
  final ApiClient apiClient;
  io.Socket? _socket;
  String? _authToken;
  Timer? _pollingTimer;
  bool _isFetching = false;
  DateTime? _lastFetchAt;
  Map<String, dynamic>? _activeChartSubscription;
  void Function()? _onChartReconnect;
  final List<void Function(Map<String, dynamic>)> _chartTickListeners = [];

  static const List<String> _defaultTrackedSymbols = [
    'BTC/USDT',
    'ETH/USDT',
    'SOL/USDT',
    'RELIANCE',
    'TCS',
    'HDFCBANK',
    'INFY',
    'NIFTY 50',
    'BANKNIFTY',
    'SENSEX',
    'GOLD 1KG',
    'SILVER 30KG',
    'CRUDEOIL',
    'AAPL',
    'NVDA',
    'MSFT',
    'TSLA',
  ];

  /// The server streams at most 300 symbols per connection.
  static const int _maxTrackedSymbols = 250;
  static const Duration _offlinePollInterval = Duration(seconds: 5);
  static const Duration _connectedPollInterval = Duration(seconds: 30);
  final Set<String> _trackedSymbols = {..._defaultTrackedSymbols};
  final Set<String> _pinnedSymbols = {};

  LiveQuotesNotifier({required this.apiClient}) : super({}) {
    final bool isTest =
        !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (!isTest) {
      _initSocket();
      _startPollingFallback();
    }
  }

  void _initSocket({String? token}) {
    try {
      _authToken = token ?? _authToken;
      final base = ApiConstants.baseUrl.replaceAll('/api/v1', '');
      final options = io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1000);

      if (_authToken != null && _authToken!.isNotEmpty) {
        options.setAuth({'token': _authToken});
      }

      _socket = io.io(
        base,
        options.build(),
      );

      _socket?.onConnect((_) {
        _socket?.emit('join_ticker', {'symbols': _trackedSymbols.toList()});
        if (_activeChartSubscription != null) {
          _socket?.emit('chart:subscribe', _activeChartSubscription);
          _onChartReconnect?.call();
        }
      });

      _socket?.on('ticker_tick', (data) {
        if (data is Map<String, dynamic>) {
          _updateQuote(LiveQuote.fromJson(data));
        }
      });

      _socket?.on('chart:tick', (data) {
        if (data is Map<String, dynamic>) {
          for (final listener in List.of(_chartTickListeners)) {
            listener(data);
          }
        }
      });
    } catch (_) {
      // Non-fatal, polling fallback will handle ticks
    }
  }

  /// Subscribe to TradingView-style Lightweight Chart live streaming ticks
  void subscribeChart({
    required String symbol,
    required String interval,
    void Function()? onReconnect,
  }) {
    _activeChartSubscription = {
      'symbol': symbol,
      'interval': interval,
    };
    _onChartReconnect = onReconnect;
    final bool isTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (!isTest && _socket?.connected == true) {
      _socket?.emit('chart:subscribe', _activeChartSubscription);
    }
  }

  /// Unsubscribe from TradingView-style Lightweight Chart live streaming ticks
  void unsubscribeChart({String? symbol, String? interval}) {
    _activeChartSubscription = null;
    _onChartReconnect = null;
    final bool isTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (!isTest && _socket?.connected == true) {
      _socket?.emit('chart:unsubscribe', {
        if (symbol != null) 'symbol': symbol,
        if (interval != null) 'interval': interval,
      });
    }
  }

  /// Add real-time listener for incoming chart forming candle ticks
  void addChartTickListener(void Function(Map<String, dynamic>) listener) {
    _chartTickListeners.add(listener);
  }

  /// Remove chart tick listener
  void removeChartTickListener(void Function(Map<String, dynamic>) listener) {
    _chartTickListeners.remove(listener);
  }

  /// Update socket auth credentials and reconnect to join user channel
  void updateAuthToken(String? token) {
    _authToken = token;
    final bool isTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (isTest) return;

    if (_socket != null) {
      if (token != null && token.isNotEmpty) {
        _socket?.io.options?['auth'] = {'token': token};
      } else {
        _socket?.io.options?.remove('auth');
      }
      if (_socket?.connected == true) {
        _socket?.disconnect().connect();
      } else {
        _socket?.connect();
      }
    }
  }

  /// Use a renewed token for the next connection, without dropping the current one.
  void setAuthToken(String token) {
    _authToken = token;
    _socket?.io.options?['auth'] = {'token': token};
  }

  /// True while the first prices are overdue, typically because the server is waking up.
  final ValueNotifier<bool> isWaitingForServer = ValueNotifier<bool>(false);
  Timer? _waitingTimer;

  void _markServerResponding() {
    _waitingTimer?.cancel();
    if (isWaitingForServer.value) isWaitingForServer.value = false;
  }

  /// Subscribe to instruments opened by the user, including searched symbols.
  void trackSymbol(String symbol) => trackSymbols([symbol]);

  /// Subscribe to several instruments at once (visible rows, holdings).
  void trackSymbols(Iterable<String> symbols) {
    final added = <String>[];
    for (final symbol in symbols) {
      final normalized = symbol.trim().toUpperCase();
      if (normalized.isNotEmpty && _trackedSymbols.add(normalized)) {
        added.add(normalized);
      }
    }
    if (added.isEmpty) return;

    // Drop the oldest browsed symbols so long scrolling stays within the limit.
    final evicted = <String>[];
    if (_trackedSymbols.length > _maxTrackedSymbols) {
      final activeChart = _activeChartSubscription?['symbol']?.toString().toUpperCase();
      evicted.addAll(_trackedSymbols
          .where((s) =>
              !_defaultTrackedSymbols.contains(s) &&
              !_pinnedSymbols.contains(s) &&
              !added.contains(s) &&
              s != activeChart)
          .take(_trackedSymbols.length - _maxTrackedSymbols));
      _trackedSymbols.removeAll(evicted);
    }

    final bool isTest =
        !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (isTest) return;
    if (_socket?.connected == true) {
      if (evicted.isNotEmpty) {
        _socket?.emit('leave_ticker', {'symbols': evicted});
      }
      // The server answers a join with the latest quote it holds.
      _socket?.emit('join_ticker', {'symbols': added});
    } else {
      _fetchLiveQuotes();
    }
  }

  /// Track symbols that must never be dropped, such as the user's holdings.
  void pinSymbols(Iterable<String> symbols) {
    final normalized = symbols.map((s) => s.trim().toUpperCase()).toSet();
    _pinnedSymbols
      ..clear()
      ..addAll(normalized);
    trackSymbols(normalized);
  }

  void _startPollingFallback() {
    _waitingTimer = Timer(const Duration(seconds: 4), () {
      if (state.isEmpty) isWaitingForServer.value = true;
    });

    // Initial fetch immediately
    _fetchLiveQuotes();

    // The socket delivers every price change. HTTP only fills in while it is
    // down, plus an occasional safety refresh while it is up.
    _pollingTimer = Timer.periodic(_offlinePollInterval, (_) {
      final last = _lastFetchAt;
      final isFresh = last != null &&
          DateTime.now().difference(last) < _connectedPollInterval;
      if (_socket?.connected == true && isFresh) return;
      _fetchLiveQuotes();
    });
  }

  Future<void> _fetchLiveQuotes() async {
    final bool isTest =
        !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (isTest || _isFetching) return;
    _isFetching = true;
    try {
      final symbolsParam = _trackedSymbols.join(',');
      final res = await apiClient.get<Map<String, dynamic>>(
        '/market-data/quotes',
        queryParameters: {'symbols': symbolsParam, 'source': 'live'},
      );

      if (res.statusCode == 200 && res.data?['success'] == true) {
        final list = res.data!['quotes'] as List<dynamic>? ?? [];
        if (list.isNotEmpty) {
          final Map<String, LiveQuote> updated = Map.from(state);
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              final quote = LiveQuote.fromJson(item);
              if (quote.symbol.isNotEmpty && quote.price > 0) {
                updated[quote.symbol] = quote;
              }
            }
          }
          state = updated;
          _lastFetchAt = DateTime.now();
          _markServerResponding();

          // Keep live candle formation active even on HTTP fallback / during socket reconnect
          if (_socket?.connected != true &&
              _activeChartSubscription != null &&
              _chartTickListeners.isNotEmpty) {
            final activeSym = _activeChartSubscription!['symbol'];
            final activeInterval = _activeChartSubscription!['interval'];
            if (activeSym != null) {
              final activeQuote = updated[activeSym.toString().toUpperCase()];
              if (activeQuote != null && activeQuote.price > 0) {
                // Price-only tick: the quote's high/low cover the whole day, so
                // they must not be drawn as this candle's wicks. The trade's own
                // time keeps a closed market from growing new candles.
                final tickPayload = <String, dynamic>{
                  'symbol': activeSym,
                  'interval': activeInterval,
                  'time': activeQuote.timestamp.millisecondsSinceEpoch ~/ 1000,
                  'close': activeQuote.price,
                  'aligned': false,
                  'delayed': activeQuote.status != 'LIVE' &&
                      activeQuote.status != 'CLOSED',
                };
                for (final listener in List.of(_chartTickListeners)) {
                  listener(tickPayload);
                }
              }
            }
          }
        }
      }
    } catch (_) {
      // Transient error, the next poll will retry
    } finally {
      _isFetching = false;
    }
  }

  void _updateQuote(LiveQuote quote) {
    if (quote.symbol.isEmpty || quote.price <= 0) return;
    _markServerResponding();
    state = {
      ...state,
      quote.symbol: quote,
    };
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _waitingTimer?.cancel();
    isWaitingForServer.dispose();
    _socket?.dispose();
    super.dispose();
  }
}
