import mongoose from 'mongoose';
import { Order } from '../../models';
import { SocketService } from '../../services/socket.service';
import { PaperTradingEngine } from '../orders/paperEngine.service';
import { AngelOneService } from './angelOne.service';
import { MarketQuote } from './marketData.service';
import { withDeadline } from './quoteProviders';
import { RealtimeMarketService } from './realtimeMarket.service';

const TICKER_ROOM = 'ticker:';
const CYCLE_MS = 1000;
const ORDER_REFRESH_MS = 5000;

/**
 * Pushes live quotes to exactly the symbols clients are watching, and matches pending paper
 * orders against the same prices.
 */
export class TickerBroadcastService {
  private static running = false;
  private static timer: NodeJS.Timeout | null = null;
  private static lastSent = new Map<string, string>();
  private static streamed = new Set<string>();
  private static orderSymbols: string[] = [];
  private static ordersCheckedAt = 0;
  private static busy = new Set<string>();

  public static start(): void {
    if (this.running) return;
    this.running = true;
    this.loop();
  }

  public static stop(): void {
    this.running = false;
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  /** A slow symbol is skipped until its request settles, so it neither piles up nor delays the rest. */
  private static async loop(): Promise<void> {
    const startedAt = Date.now();
    const cycle = this.runCycle().catch((err) => console.warn('[Ticker] Cycle failed:', err?.message || err));
    await withDeadline(cycle, CYCLE_MS, undefined);
    if (!this.running) return;
    this.timer = setTimeout(() => this.loop(), Math.max(100, CYCLE_MS - (Date.now() - startedAt)));
  }

  private static watchedSymbols(): string[] {
    const rooms = SocketService.getIO()?.sockets.adapter.rooms;
    if (!rooms) return [];
    return Array.from(rooms.keys())
      .filter((room) => room.startsWith(TICKER_ROOM))
      .map((room) => room.slice(TICKER_ROOM.length));
  }

  private static async refreshOrderSymbols(): Promise<void> {
    if (Date.now() - this.ordersCheckedAt < ORDER_REFRESH_MS || mongoose.connection.readyState !== 1) return;
    this.ordersCheckedAt = Date.now();
    this.orderSymbols = await Order.distinct('symbol', { status: 'PENDING' });
  }

  public static async runCycle(): Promise<void> {
    await this.refreshOrderSymbols().catch(() => undefined);
    const watched = this.watchedSymbols();
    const symbols = Array.from(new Set([...watched, ...this.orderSymbols]));
    this.syncStreams(symbols);

    await Promise.all(symbols.filter((symbol) => !this.busy.has(symbol)).map(async (symbol) => {
      this.busy.add(symbol);
      try {
        const quote = await RealtimeMarketService.getLiveQuote(symbol).catch(() => null);
        if (!quote) return;
        this.publish(symbol, quote);
        if (this.orderSymbols.includes(symbol) && quote.status !== 'SIMULATED') {
          await PaperTradingEngine.evaluateOpenOrders(symbol, quote).catch(() => undefined);
        }
      } finally {
        this.busy.delete(symbol);
      }
    }));

    for (const symbol of this.lastSent.keys()) {
      if (!symbols.includes(symbol)) this.lastSent.delete(symbol);
    }
  }

  /** Emits only when something a client displays has changed. */
  private static publish(symbol: string, quote: MarketQuote): void {
    const signature = `${quote.price}|${quote.change}|${quote.volume}|${quote.status}`;
    if (this.lastSent.get(symbol) === signature) return;
    this.lastSent.set(symbol, signature);
    SocketService.emitTickerUpdate(symbol, quote);
    const candleTick = {
      symbol,
      timestamp: Math.floor(Date.parse(quote.timestamp) / 1000),
      price: quote.price,
      volume: quote.volume,
      status: quote.status,
    };
    for (const interval of ['1m', '5m', '15m', '1h', '1d']) {
      SocketService.emitCandleUpdate(symbol, interval, candleTick);
    }
  }

  private static syncStreams(symbols: string[]): void {
    if (!AngelOneService.isConfigured()) return;
    const wanted = new Set(symbols.filter((s) => {
      const { exchange } = RealtimeMarketService.getMapping(s);
      return exchange === 'NSE' || exchange === 'BSE' || exchange === 'MCX';
    }));
    // Subscribing is idempotent and retried each cycle, so tokens that load later are picked up
    for (const symbol of wanted) AngelOneService.subscribe(symbol, `${TICKER_ROOM}${symbol}`);
    for (const symbol of this.streamed) {
      if (!wanted.has(symbol)) AngelOneService.unsubscribe(symbol, `${TICKER_ROOM}${symbol}`);
    }
    this.streamed = wanted;
  }
}
