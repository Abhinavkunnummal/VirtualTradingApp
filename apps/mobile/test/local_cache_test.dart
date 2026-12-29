import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tradeverse_mobile/core/network/api_client.dart';
import 'package:tradeverse_mobile/core/network/token_storage.dart';
import 'package:tradeverse_mobile/core/storage/local_cache.dart';
import 'package:tradeverse_mobile/features/portfolio/presentation/providers/portfolio_provider.dart';

void main() {
  const day = Duration(days: 1);
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('local_cache_test'));
  tearDown(() => root.deleteSync(recursive: true));

  LocalCache openCache() => LocalCache(directory: () async => root);

  test('responses survive an app restart', () async {
    await openCache().write('candles_BTC/USDT_15m', [
      {'time': 1, 'close': 2.5}
    ]);
    final entry = await openCache().read('candles_BTC/USDT_15m', maxAge: day);
    expect(entry!.value, [
      {'time': 1, 'close': 2.5}
    ]);
    expect(await openCache().read('other', maxAge: day), isNull);
  });

  test('ignores old and damaged entries, and forgets everything when cleared', () async {
    final cache = openCache();
    await cache.write('a', {'x': 1});
    final file = File('${root.path}/responses/a.json');
    file.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    expect(await openCache().read('a', maxAge: day), isNull);

    file.writeAsStringSync('{broken');
    expect(await openCache().read('a', maxAge: day), isNull);

    await cache.clear();
    expect(await cache.read('a', maxAge: day), isNull);
    expect(file.existsSync(), isFalse);
  });

  test('portfolio opens from the saved copy while the server is unreachable', () async {
    final cache = LocalCache();
    await cache.write('portfolio_u1', {
      'totalPortfolioValue': 5000,
      'availableCash': 4000,
      'holdings': <dynamic>[],
    });
    final notifier = PortfolioNotifier(
      // Nothing listens here, so requests fail at once
      apiClient: ApiClient(tokenStorage: _NoTokens(), baseUrl: 'http://127.0.0.1:1'),
      isDemo: false,
      cache: cache,
      cacheKey: 'portfolio_u1',
    );
    addTearDown(notifier.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final state = notifier.debugState;
    expect(state.hasError, isFalse);
    expect(state.value!.availableCash, 4000);
  });
}

class _NoTokens extends TokenStorage {
  @override
  Future<String?> getAccessToken() async => null;
}
