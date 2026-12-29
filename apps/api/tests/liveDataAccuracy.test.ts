import {
  ChartStreamService,
  aggregateCandleTick,
  getIntervalStartTime,
  normalizeInterval,
  toBinanceStream,
} from '../src/modules/market-data/chartStream.service';
import { isMarketClosed, clampToSession, isBeforeOpen, usEasternOffset } from '../src/modules/market-data/marketSession';
import { Batcher, parseYahooMeta, roundPrice, withDeadline } from '../src/modules/market-data/quoteProviders';
import { RealtimeMarketService } from '../src/modules/market-data/realtimeMarket.service';
import { SocketService } from '../src/services/socket.service';

const utc = (iso: string) => Date.parse(iso) / 1000;

describe('Live data accuracy', () => {
  it('keeps precision for sub-dollar prices', () => {
    expect(roundPrice(0.049084321)).toBe(0.0490843);
    expect(roundPrice(0.0000039)).toBe(0.0000039);
    expect(roundPrice(48882.978)).toBe(48882.98);
  });

  it('does not mistake stocks for crypto pairs', () => {
    expect(RealtimeMarketService.canonicalizeSymbol('SOLARINDS')).toBe('SOLARINDS');
    expect(RealtimeMarketService.canonicalizeSymbol('SOL')).toBe('SOL/USDT');
    expect(RealtimeMarketService.canonicalizeSymbol('PEPEUSDT')).toBe('PEPE/USDT');
  });

  it('keeps monthly and minute intervals apart', () => {
    expect(normalizeInterval('1M')).toBe('1mo');
    expect(normalizeInterval('1m')).toBe('1m');
    expect(toBinanceStream('BTC/USDT', '1M')).toBe('btcusdt@kline_1M');
  });

  it('aligns ticks to the bars of the existing series', () => {
    const open = utc('2026-12-24T03:45:00Z'); // 09:15 IST
    expect(getIntervalStartTime(utc('2026-12-24T05:00:00Z'), '1h', open)).toBe(utc('2026-12-24T04:45:00Z'));
    expect(getIntervalStartTime(utc('2026-12-24T09:30:00Z'), '1d', open)).toBe(open);
    const month = utc('2026-11-30T18:30:00Z'); // 1 December IST
    expect(getIntervalStartTime(utc('2026-12-24T09:30:00Z'), '1mo', month)).toBe(month);
    expect(getIntervalStartTime(utc('2027-01-04T09:30:00Z'), '1mo', month)).toBe(utc('2027-01-01T00:00:00Z'));
  });

  it('extends the current daily bar rather than opening a second one', () => {
    const bar = { time: utc('2026-12-24T03:45:00Z'), open: 1230, high: 1235, low: 1223, close: 1225, volume: 10 };
    const { candle, isNewCandle } = aggregateCandleTick(bar, 1240, 5, utc('2026-12-24T09:00:00Z'), '1d');
    expect(isNewCandle).toBe(false);
    expect(candle).toEqual({ ...bar, high: 1240, close: 1240, volume: 15 });
  });

  it('handles session boundaries and US daylight saving', () => {
    expect(clampToSession('NSE', utc('2026-12-24T10:08:07Z'))).toBe(utc('2026-12-24T09:59:59Z'));
    expect(clampToSession('NSE', utc('2026-12-24T08:00:00Z'))).toBe(utc('2026-12-24T08:00:00Z'));
    expect(isBeforeOpen('NSE', utc('2026-12-24T03:40:00Z'))).toBe(true);
    expect(clampToSession('CRYPTO', 123)).toBe(123);
    expect(usEasternOffset(utc('2026-12-24T12:00:00Z'))).toBe(-5 * 3600);
    expect(usEasternOffset(utc('2026-07-01T12:00:00Z'))).toBe(-4 * 3600);
  });

  it('derives the change from the reported percentage when previousClose is wrong', () => {
    const quote = parseYahooMeta({
      regularMarketPrice: 101, regularMarketChangePercent: 1, previousClose: 101, regularMarketTime: 5,
    });
    expect(quote?.change).toBeCloseTo(1);
  });

  it('reports a closed exchange once the final price has settled', () => {
    const start = utc('2026-12-24T03:45:00Z');
    const end = utc('2026-12-24T10:00:00Z');
    const meta = {
      regularMarketPrice: 1228.8,
      regularMarketTime: end,
      currentTradingPeriod: { pre: { start, end: start }, regular: { start, end }, post: { start: end, end } },
    };
    const closedAt = (iso: string) => parseYahooMeta(meta, [], utc(iso))?.marketClosed;
    expect(closedAt('2026-12-24T03:00:00Z')).toBe(true);
    expect(closedAt('2026-12-24T06:00:00Z')).toBe(false);
    expect(closedAt('2026-12-24T10:10:00Z')).toBe(false); // Yahoo has not caught up yet
    expect(closedAt('2026-12-26T06:00:00Z')).toBe(true);
    expect(parseYahooMeta({ regularMarketPrice: 1 })?.marketClosed).toBe(false);
  });

  it('knows when each exchange is closed', () => {
    const closed = (exchange: string, now: string, trade: string, latest = trade) =>
      isMarketClosed(exchange, utc(trade), utc(latest), utc(now));

    // India: Tuesday session, after the bell, weekend
    expect(closed('NSE', '2026-12-29T06:00:00Z', '2026-12-29T05:59:58Z')).toBe(false);
    expect(closed('NSE', '2026-12-29T12:03:00Z', '2026-12-29T10:38:12Z')).toBe(true);
    expect(closed('BSE', '2026-12-26T06:00:00Z', '2026-12-24T10:00:00Z')).toBe(true);
    // A quiet share on a trading day, then a holiday on which nothing traded
    expect(closed('NSE', '2026-12-29T06:00:00Z', '2026-12-28T09:00:00Z', '2026-12-29T05:59:00Z')).toBe(false);
    expect(closed('NSE', '2026-12-25T06:00:00Z', '2026-12-24T10:00:00Z')).toBe(true);
    // MCX closes at 23:55 IST in the US winter and 23:30 in summer
    expect(closed('MCX', '2026-12-29T18:20:00Z', '2026-12-29T18:19:00Z')).toBe(false);
    expect(closed('MCX', '2026-12-29T18:26:00Z', '2026-12-29T18:24:00Z')).toBe(true);
    expect(closed('MCX', '2026-07-01T18:05:00Z', '2026-07-01T17:59:00Z')).toBe(true);
    // US: regular hours, last close seen before the open, and real extended-hours trades
    expect(closed('US', '2026-12-29T15:00:00Z', '2026-12-29T14:59:00Z')).toBe(false);
    expect(closed('US', '2026-12-29T12:03:00Z', '2026-12-28T21:00:00Z')).toBe(true);
    expect(closed('US', '2026-12-29T12:03:00Z', '2026-12-29T12:02:00Z')).toBe(false);
    expect(closed('US', '2026-12-29T21:05:00Z', '2026-12-29T21:00:01Z')).toBe(true);
    // Crypto never closes
    expect(closed('CRYPTO', '2026-12-26T06:00:00Z', '2026-12-20T00:00:00Z')).toBe(false);
  });

  it('batches lookups and resolves unknown keys to null', async () => {
    const run = jest.fn(async (keys: string[]) => new Map(keys.filter((k) => k !== 'x').map((k) => [k, k + '!'])));
    const batcher = new Batcher<string>(run, 2, 1);
    expect(await Promise.all(['a', 'b', 'a', 'x'].map((k) => batcher.load(k)))).toEqual(['a!', 'b!', 'a!', null]);
    expect(run.mock.calls.map(([keys]) => keys)).toEqual([['a', 'b'], ['x']]);
  });

  it('recovers a symbol whose price request never returns', async () => {
    jest.useFakeTimers();
    const refresh = jest.spyOn(RealtimeMarketService as any, 'refreshQuote');
    try {
      refresh.mockImplementation(() => new Promise(() => undefined));
      const stuck = RealtimeMarketService.getLiveQuote('STUCKCO');
      expect(RealtimeMarketService.getLiveQuote('STUCKCO')).toBeInstanceOf(Promise);
      expect(refresh).toHaveBeenCalledTimes(1); // shared while in flight

      // A screen gives up early, and is told that no real price is known
      const display = RealtimeMarketService.getDisplayQuote('STUCKCO', 400);
      await jest.advanceTimersByTimeAsync(400);
      expect(await display).toBeUndefined();

      await jest.advanceTimersByTimeAsync(15 * 1000);
      await stuck;
      refresh.mockResolvedValue({ symbol: 'STUCKCO', price: 7 });
      expect(await RealtimeMarketService.getLiveQuote('STUCKCO')).toMatchObject({ price: 7 });
    } finally {
      refresh.mockRestore();
      jest.useRealTimers();
    }
  });

  it('shows the last real price while a refresh is slow', async () => {
    RealtimeMarketService.applyTick({
      symbol: 'BTC/USDT', price: 50000, prevClose: 49000, timestamp: Date.now() / 1000,
    } as any);
    const live = jest.spyOn(RealtimeMarketService, 'getLiveQuote').mockReturnValue(new Promise(() => undefined));
    try {
      expect(await RealtimeMarketService.getDisplayQuote('BTC/USDT', 5)).toMatchObject({ price: 50000, status: 'LIVE' });
    } finally {
      live.mockRestore();
    }
    expect(await withDeadline(Promise.resolve(1), 50, 2)).toBe(1);
    await expect(withDeadline(Promise.reject(new Error('x')), 50, 2)).rejects.toThrow('x');
  });

  it('never streams simulated prices to a chart and stops at stale trades', async () => {
    ChartStreamService.resetForTesting();
    const emit = jest.fn();
    jest.spyOn(SocketService, 'getIO').mockReturnValue({ to: () => ({ emit }) } as any);
    const quote = jest.spyOn(RealtimeMarketService, 'getLiveQuote');
    quote.mockResolvedValue({ price: 5, status: 'SIMULATED', timestamp: new Date().toISOString() } as any);
    const socket = { id: 's', join: jest.fn(), leave: jest.fn(), emit: jest.fn() } as any;
    ChartStreamService.handleSubscribe(socket, { symbol: 'RELIANCE', interval: '5m' });
    await ChartStreamService.pollSingleNonCrypto('RELIANCE');
    expect(emit).not.toHaveBeenCalled();

    const at = (iso: string, price: number) => ({ price, volume: 100, status: 'DELAYED', timestamp: iso } as any);
    quote.mockResolvedValue(at('2026-12-24T08:01:00.000Z', 1228));
    await ChartStreamService.pollSingleNonCrypto('RELIANCE');
    quote.mockResolvedValue(at('2026-12-24T07:00:00.000Z', 900));
    await ChartStreamService.pollSingleNonCrypto('RELIANCE');
    expect(emit).toHaveBeenCalledTimes(1);
    expect(emit.mock.calls[0][1]).toMatchObject({ close: 1228, delayed: true, time: utc('2026-12-24T08:00:00Z') });

    jest.restoreAllMocks();
    ChartStreamService.resetForTesting();
  });
});
