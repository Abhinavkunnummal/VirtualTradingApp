import { Socket } from 'socket.io';
import { config } from '../../config';
import { RealtimeMarketService } from './realtimeMarket.service';
import { AngelOneService } from './angelOne.service';
import { SocketService } from '../../services/socket.service';
import { RateLimitBudgetGuard, sharedAlphaVantageBudget } from './rateLimitBudget';
import { CandleInterval } from './marketData.service';
import { clampToSession, isBeforeOpen } from './marketSession';
import { binanceGet } from './quoteProviders';
import { settleOnFailure } from './socketGuard';

export { RateLimitBudgetGuard, sharedAlphaVantageBudget };

export interface ChartCandle {
  time: number; // Unix timestamp in seconds (for Lightweight Charts)
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

export interface ChartTickPayload {
  symbol: string;
  interval: string;
  time: number; // Unix timestamp in seconds
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
  delayed?: boolean;
}

/**
 * Returns candle duration in seconds.
 */
export function getIntervalSeconds(interval: string): number {
  switch (interval.toLowerCase()) {
    case '1m':
      return 60;
    case '5m':
      return 300;
    case '15m':
      return 900;
    case '30m':
      return 1800;
    case '1h':
      return 3600;
    case '4h':
      return 14400;
    case '1d':
      return 86400;
    case '1w':
      return 604800;
    case '1mo':
      return 2592000;
    default:
      return 900;
  }
}

/** Lowercases an interval while keeping '1M' (month) distinct from '1m' (minute). */
export function normalizeInterval(interval?: string): string {
  const raw = (interval || '15m').trim();
  return raw === '1M' ? '1mo' : raw.toLowerCase();
}

/**
 * Computes interval bucket start timestamp in unix seconds.
 * Pass the start of a known bar as `anchor` to follow that series' own alignment: Indian hourly
 * bars start at 09:15 and daily bars at the session open, not on UTC boundaries.
 */
export function getIntervalStartTime(timestampSec: number, interval: string, anchor?: number): number {
  const normInterval = normalizeInterval(interval);
  if (normInterval === '1mo') {
    const d = new Date(timestampSec * 1000);
    if (anchor !== undefined) {
      // 15 days in is safely inside the anchor's month in every exchange timezone
      const a = new Date((anchor + 15 * 86400) * 1000);
      if (a.getUTCFullYear() === d.getUTCFullYear() && a.getUTCMonth() === d.getUTCMonth()) return anchor;
    }
    return Math.floor(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1) / 1000);
  }
  if (anchor !== undefined) {
    const step = getIntervalSeconds(normInterval);
    return anchor + Math.floor((timestampSec - anchor) / step) * step;
  }
  if (normInterval === '1d') {
    const d = new Date(timestampSec * 1000);
    return Math.floor(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()) / 1000);
  }
  const sec = getIntervalSeconds(normInterval);
  return Math.floor(timestampSec / sec) * sec;
}

export interface CandleAggregationResult {
  candle: ChartCandle;
  isNewCandle: boolean;
}

/**
 * Aggregates a price tick into the forming candle.
 * Returns the forming candle and whether a new interval rollover occurred.
 */
export function aggregateCandleTick(
  currentCandle: ChartCandle | null | undefined,
  price: number,
  volume = 0,
  timestampSec = Math.floor(Date.now() / 1000),
  interval = '15m'
): CandleAggregationResult {
  const intervalStartTime = getIntervalStartTime(timestampSec, interval, currentCandle?.time);

  if (!currentCandle || intervalStartTime > currentCandle.time) {
    const isNew = currentCandle !== null && currentCandle !== undefined;
    return {
      candle: {
        time: intervalStartTime,
        open: price,
        high: price,
        low: price,
        close: price,
        volume: volume || 0,
      },
      isNewCandle: isNew,
    };
  }

  return {
    candle: {
      time: currentCandle.time,
      open: currentCandle.open,
      high: Math.max(currentCandle.high, price),
      low: Math.min(currentCandle.low, price),
      close: price,
      volume: currentCandle.volume + (volume || 0),
    },
    isNewCandle: false,
  };
}

/**
 * Maps user symbol to Binance format (e.g. BTC/USDT -> btcusdt).
 */
export function toBinanceSymbol(symbol: string): string {
  let s = symbol.toUpperCase().replace('/', '').replace('-', '').trim();
  if (!s.endsWith('USDT') && !s.endsWith('USD') && !s.endsWith('BUSD')) {
    s = `${s}USDT`;
  }
  return s.toLowerCase();
}

/**
 * Formats stream name for Binance Kline stream.
 */
export function toBinanceStream(symbol: string, interval: string): string {
  const norm = normalizeInterval(interval);
  return `${toBinanceSymbol(symbol)}@kline_${norm === '1mo' ? '1M' : norm}`;
}

export interface RoomSubscription {
  symbol: string;
  interval: string;
  roomName: string;
}

/**
 * Real-time Chart Streaming Service:
 * - Bridges Binance WebSocket for 24/7 tick-for-tick crypto klines
 * - Shared rate-limited poller for non-crypto symbols (Alpha Vantage guard)
 * - Candle aggregation and interval rollover
 * - Automatic subscription and connection cleanup when rooms are empty
 */
export class ChartStreamService {
  private static binanceWs: WebSocket | null = null;
  private static activeWsUrl: string = config.binanceWsUrl;
  private static reconnectTimer: NodeJS.Timeout | null = null;
  private static reconnectDelay = 1000;
  private static isConnectingWs = false;
  private static lastKlineAt = 0;
  private static cryptoPollTimer: NodeJS.Timeout | null = null;
  private static isPollingCrypto = false;

  // Active Binance streams -> set of RoomSubscriptions
  private static binanceStreamToRooms = new Map<string, Map<string, RoomSubscription>>();

  // Active non-crypto symbols -> set of intervals
  private static activeNonCrypto = new Map<string, Set<string>>();
  private static nonCryptoPollTimer: NodeJS.Timeout | null = null;
  private static isPollingNonCrypto = false;

  // Room tracking: roomName -> Set of socket IDs
  private static roomSubscribers = new Map<string, Set<string>>();

  // Socket tracking: socket ID -> Set of roomNames
  private static socketSubscriptions = new Map<string, Set<string>>();

  // Current forming candle per room: roomName -> ChartCandle
  private static formingCandles = new Map<string, ChartCandle>();

  // Rooms whose forming candle is still being loaded from history
  private static seedingRooms = new Set<string>();

  // Last cumulative day volume seen per symbol
  private static lastDayVolume = new Map<string, number>();

  // Alpha Vantage quota shared with AlphaVantageService
  private static budgetGuard = sharedAlphaVantageBudget;

  // Finnhub WebSocket for US real-time trades
  private static finnhubWs: WebSocket | null = null;
  private static isConnectingFinnhub = false;
  private static finnhubRooms = new Map<string, Set<string>>();

  static {
    // Listen to Angel One real-time ticks
    AngelOneService.addTickListener((tick) => {
      RealtimeMarketService.applyTick({ ...tick, dayVolume: tick.volume });
      const volume = ChartStreamService.takeVolumeDelta(tick.symbol, tick.volume);
      ChartStreamService.broadcastLiveTick(tick.symbol, tick.price, volume, tick.timestamp, false);
    });
  }

  public static isDelayed(symbol: string): boolean {
    const mapping = RealtimeMarketService.getMapping(symbol);
    if (mapping.category === 'CRYPTO') {
      return false; // Binance Spot live stream 24/7
    }
    if (mapping.exchange === 'NSE' || mapping.exchange === 'BSE' || mapping.exchange === 'MCX') {
      return !AngelOneService.isConnected();
    }
    if (mapping.exchange === 'US') {
      return !(this.finnhubWs && this.finnhubWs.readyState === WebSocket.OPEN);
    }
    return true;
  }

  public static getBudgetGuard(): RateLimitBudgetGuard {
    return this.budgetGuard;
  }

  public static getFormingCandle(symbol: string, interval = '15m'): ChartCandle | undefined {
    const canonical = RealtimeMarketService.canonicalizeSymbol(symbol);
    const roomName = `chart:${canonical}:${normalizeInterval(interval)}`;
    return this.formingCandles.get(roomName);
  }

  public static getSubscriberCount(roomName: string): number {
    return this.roomSubscribers.get(roomName)?.size || 0;
  }

  /**
   * Handle socket client subscription to "chart:subscribe"
   */
  public static handleSubscribe(
    socket: Socket,
    data: { symbol: string; interval?: string }
  ): void {
    if (!data?.symbol || typeof data.symbol !== 'string') return;

    const symbol = RealtimeMarketService.canonicalizeSymbol(data.symbol);
    if (!symbol) return;
    const interval = normalizeInterval(data.interval);
    const roomName = `chart:${symbol}:${interval}`;

    // Join Socket.IO room
    socket.join(roomName);

    // Track for this socket
    if (!this.socketSubscriptions.has(socket.id)) {
      this.socketSubscriptions.set(socket.id, new Set());
    }
    this.socketSubscriptions.get(socket.id)!.add(roomName);

    // Track for room
    if (!this.roomSubscribers.has(roomName)) {
      this.roomSubscribers.set(roomName, new Set());
    }
    const subscribers = this.roomSubscribers.get(roomName)!;
    const isFirstSubscriber = subscribers.size === 0;
    subscribers.add(socket.id);

    // Emit existing forming candle immediately if cached
    const existing = this.formingCandles.get(roomName);
    if (existing) {
      const payload: ChartTickPayload = {
        symbol,
        interval,
        time: existing.time,
        open: existing.open,
        high: existing.high,
        low: existing.low,
        close: existing.close,
        volume: existing.volume,
        delayed: RealtimeMarketService.peekQuote(symbol)?.status !== 'CLOSED' && this.isDelayed(symbol),
      };
      socket.emit('chart:tick', payload);
    }

    // Register upstream stream if first subscriber
    if (isFirstSubscriber) {
      const isCrypto = this.isCryptoSymbol(symbol);
      if (isCrypto) {
        this.registerCryptoStream(symbol, interval, roomName);
      } else {
        this.registerNonCryptoStream(symbol, interval, roomName);
      }
    }
  }

  /**
   * Handle socket client unsubscription from "chart:unsubscribe"
   */
  public static handleUnsubscribe(
    socket: Socket,
    data?: { symbol?: string; interval?: string }
  ): void {
    const socketRooms = this.socketSubscriptions.get(socket.id);
    if (!socketRooms || socketRooms.size === 0) return;

    const targetSymbol = data?.symbol ? RealtimeMarketService.canonicalizeSymbol(data.symbol) : null;
    const targetInterval = data?.interval ? normalizeInterval(data.interval) : null;

    const roomsToLeave: string[] = [];
    for (const roomName of socketRooms) {
      const [, roomSymbol, roomInterval] = roomName.split(':');
      if (
        (!targetSymbol || targetSymbol === roomSymbol) &&
        (!targetInterval || targetInterval === roomInterval)
      ) {
        roomsToLeave.push(roomName);
      }
    }

    for (const roomName of roomsToLeave) {
      socket.leave(roomName);
      socketRooms.delete(roomName);

      const subscribers = this.roomSubscribers.get(roomName);
      if (subscribers) {
        subscribers.delete(socket.id);
        if (subscribers.size === 0) {
          this.roomSubscribers.delete(roomName);
          this.cleanupEmptyRoom(roomName);
        }
      }
    }

    if (socketRooms.size === 0) {
      this.socketSubscriptions.delete(socket.id);
    }
  }

  /**
   * Handle socket disconnection
   */
  public static handleDisconnect(socket: Socket): void {
    this.handleUnsubscribe(socket);
    this.socketSubscriptions.delete(socket.id);
  }

  private static isCryptoSymbol(symbol: string): boolean {
    const mapping = RealtimeMarketService.getMapping(symbol);
    return mapping.category === 'CRYPTO';
  }

  // --- Crypto Stream Management (Binance WebSocket) ---

  private static registerCryptoStream(symbol: string, interval: string, roomName: string): void {
    const streamName = toBinanceStream(symbol, interval);

    if (!this.binanceStreamToRooms.has(streamName)) {
      this.binanceStreamToRooms.set(streamName, new Map());
    }
    this.binanceStreamToRooms.get(streamName)!.set(roomName, { symbol, interval, roomName });

    // Send SUBSCRIBE frame if WS is connected
    if (this.binanceWs && this.binanceWs.readyState === WebSocket.OPEN) {
      this.binanceWs.send(
        JSON.stringify({
          method: 'SUBSCRIBE',
          params: [streamName],
          id: Date.now(),
        })
      );
    } else {
      this.ensureBinanceWsConnected();
    }

    if (process.env.NODE_ENV === 'test') return;
    // Draw the current bar at once, and keep charts moving over REST whenever the stream is down
    this.pollCryptoStream(streamName).catch(() => undefined);
    if (!this.cryptoPollTimer) {
      this.cryptoPollTimer = setInterval(() => this.pollCryptoIfStalled(), 2000);
    }
  }

  private static async pollCryptoIfStalled(): Promise<void> {
    if (this.isPollingCrypto || Date.now() - this.lastKlineAt < 5000) return;
    this.isPollingCrypto = true;
    try {
      await Promise.allSettled(Array.from(this.binanceStreamToRooms.keys()).map((s) => this.pollCryptoStream(s)));
    } finally {
      this.isPollingCrypto = false;
    }
  }

  /** Loads the forming kline over REST and publishes it like a streamed one. */
  private static async pollCryptoStream(streamName: string): Promise<void> {
    const [pair, interval] = streamName.split('@kline_');
    const rows = await binanceGet(`/api/v3/klines?symbol=${pair.toUpperCase()}&interval=${interval}&limit=1`);
    const row = Array.isArray(rows) ? rows[0] : null;
    if (!row) return;
    this.processBinanceMessage({
      e: 'kline',
      s: pair,
      k: { t: row[0], o: row[1], h: row[2], l: row[3], c: row[4], v: row[5], i: interval },
    });
  }

  private static unregisterCryptoStream(symbol: string, interval: string, roomName: string): void {
    const streamName = toBinanceStream(symbol, interval);
    const rooms = this.binanceStreamToRooms.get(streamName);
    if (!rooms) return;

    rooms.delete(roomName);
    if (rooms.size === 0) {
      this.binanceStreamToRooms.delete(streamName);

      if (this.binanceWs && this.binanceWs.readyState === WebSocket.OPEN) {
        this.binanceWs.send(
          JSON.stringify({
            method: 'UNSUBSCRIBE',
            params: [streamName],
            id: Date.now(),
          })
        );
      }

      // If no crypto rooms remain, close the WS connection completely
      if (this.binanceStreamToRooms.size === 0) {
        if (this.cryptoPollTimer) clearInterval(this.cryptoPollTimer);
        this.cryptoPollTimer = null;
        this.closeBinanceWs();
      }
    }
  }

  private static ensureBinanceWsConnected(): void {
    if (process.env.NODE_ENV === 'test') {
      // In test mode, do not establish real network connection unless configured
      return;
    }

    if (this.binanceWs || this.isConnectingWs) return;
    if (this.binanceStreamToRooms.size === 0) return;

    this.isConnectingWs = true;
    try {
      const ws = new WebSocket(this.activeWsUrl);
      this.binanceWs = ws;

      ws.onopen = () => {
        this.isConnectingWs = false;
        this.reconnectDelay = 1000;
        const streams = Array.from(this.binanceStreamToRooms.keys());
        if (streams.length > 0) {
          ws.send(
            JSON.stringify({
              method: 'SUBSCRIBE',
              params: streams,
              id: Date.now(),
            })
          );
        }
      };

      ws.onmessage = (event: MessageEvent) => {
        try {
          const raw = typeof event.data === 'string' ? event.data : event.data?.toString();
          if (!raw) return;
          const parsed = JSON.parse(raw);
          if (parsed?.e === 'kline') this.lastKlineAt = Date.now();
          this.processBinanceMessage(parsed);
        } catch {
          // ignore parse errors
        }
      };

      ws.onerror = () => {
        // Alternate hosts: stream.binance.com refuses connections from some regions
        this.activeWsUrl =
          this.activeWsUrl === config.binanceWsUrl ? config.binanceWsFallbackUrl : config.binanceWsUrl;
      };

      ws.onclose = () => {
        if (this.binanceWs && this.binanceWs !== ws) return; // already replaced
        this.binanceWs = null;
        this.isConnectingWs = false;
        if (this.binanceStreamToRooms.size > 0) {
          this.scheduleBinanceReconnect();
        }
      };
      settleOnFailure(ws);
    } catch {
      this.binanceWs = null;
      this.isConnectingWs = false;
      this.scheduleBinanceReconnect();
    }
  }

  private static scheduleBinanceReconnect(): void {
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    if (this.binanceStreamToRooms.size === 0) return;

    const delay = Math.min(this.reconnectDelay, 30000);
    this.reconnectDelay = Math.min(this.reconnectDelay * 2, 30000);

    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      this.ensureBinanceWsConnected();
    }, delay);
  }

  private static closeBinanceWs(): void {
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.binanceWs) {
      try {
        this.binanceWs.close();
      } catch {
        // ignore
      }
      this.binanceWs = null;
    }
    this.isConnectingWs = false;
  }

  /**
   * Process incoming Binance Kline event and broadcast to subscribed rooms
   */
  public static processBinanceMessage(data: any): void {
    if (!data || data.e !== 'kline' || !data.k) return;

    const k = data.k;
    const streamName = `${String(data.s).toLowerCase()}@kline_${k.i}`;
    const rooms = this.binanceStreamToRooms.get(streamName);
    if (!rooms || rooms.size === 0) return;

    const time = Math.floor(k.t / 1000);
    const open = parseFloat(k.o);
    const high = parseFloat(k.h);
    const low = parseFloat(k.l);
    const close = parseFloat(k.c);
    const volume = parseFloat(k.v);

    for (const sub of rooms.values()) {
      const candle: ChartCandle = { time, open, high, low, close, volume };
      this.formingCandles.set(sub.roomName, candle);

      const payload: ChartTickPayload = {
        symbol: sub.symbol,
        interval: sub.interval,
        time,
        open,
        high,
        low,
        close,
        volume,
        delayed: false,
      };

      SocketService.getIO()?.to(sub.roomName).emit('chart:tick', payload);
    }
  }

  // --- Non-Crypto Stream Management (Angel One + Finnhub + Rate Guarded Fallback) ---

  private static registerNonCryptoStream(symbol: string, interval: string, roomName: string): void {
    if (!this.activeNonCrypto.has(symbol)) {
      this.activeNonCrypto.set(symbol, new Set());
    }
    this.activeNonCrypto.get(symbol)!.add(interval);

    const mapping = RealtimeMarketService.getMapping(symbol);

    // 1. If Indian equity, index or MCX commodity -> Subscribe to Angel One SmartStream
    if (mapping.exchange === 'NSE' || mapping.exchange === 'BSE' || mapping.exchange === 'MCX') {
      AngelOneService.subscribe(symbol, roomName);
    }

    // 2. If US equity and Finnhub configured -> Subscribe to Finnhub WebSocket
    if (mapping.exchange === 'US' && config.finnhubApiKey) {
      this.registerFinnhubStream(symbol, roomName);
    }

    // Start from the real forming bar so live ticks extend it instead of replacing it
    if (process.env.NODE_ENV === 'test') {
      this.pollSingleNonCrypto(symbol);
    } else {
      this.seedFormingCandle(symbol, interval).finally(() => this.pollSingleNonCrypto(symbol));
    }

    // Start shared poll loop for fallback updates if not running
    if (!this.nonCryptoPollTimer && process.env.NODE_ENV !== 'test') {
      this.nonCryptoPollTimer = setInterval(() => {
        this.pollActiveNonCrypto();
      }, 3000);
    }
  }

  private static unregisterNonCryptoStream(symbol: string, interval: string): void {
    const intervals = this.activeNonCrypto.get(symbol);
    if (!intervals) return;

    intervals.delete(interval);
    if (intervals.size === 0) {
      this.activeNonCrypto.delete(symbol);
    }

    if (this.activeNonCrypto.size === 0 && this.nonCryptoPollTimer) {
      clearInterval(this.nonCryptoPollTimer);
      this.nonCryptoPollTimer = null;
    }
  }

  // --- Finnhub US WebSocket ---

  private static registerFinnhubStream(symbol: string, roomName: string): void {
    if (!config.finnhubApiKey || process.env.NODE_ENV === 'test') return;
    const cleanSym = symbol.toUpperCase().trim();
    if (!this.finnhubRooms.has(cleanSym)) {
      this.finnhubRooms.set(cleanSym, new Set());
    }
    this.finnhubRooms.get(cleanSym)!.add(roomName);

    if (this.finnhubWs && this.finnhubWs.readyState === WebSocket.OPEN) {
      try {
        this.finnhubWs.send(JSON.stringify({ type: 'subscribe', symbol: cleanSym }));
      } catch {}
    } else {
      this.ensureFinnhubWsConnected();
    }
  }

  private static unregisterFinnhubStream(symbol: string, roomName: string): void {
    const cleanSym = symbol.toUpperCase().trim();
    const rooms = this.finnhubRooms.get(cleanSym);
    if (!rooms) return;
    rooms.delete(roomName);
    if (rooms.size === 0) {
      this.finnhubRooms.delete(cleanSym);
      if (this.finnhubWs && this.finnhubWs.readyState === WebSocket.OPEN) {
        try {
          this.finnhubWs.send(JSON.stringify({ type: 'unsubscribe', symbol: cleanSym }));
        } catch {}
      }
      if (this.finnhubRooms.size === 0 && this.finnhubWs) {
        try {
          this.finnhubWs.close();
        } catch {}
        this.finnhubWs = null;
      }
    }
  }

  private static ensureFinnhubWsConnected(): void {
    if (!config.finnhubApiKey || process.env.NODE_ENV === 'test') return;
    if (this.finnhubWs || this.isConnectingFinnhub) return;

    this.isConnectingFinnhub = true;
    try {
      const ws = new WebSocket(`wss://ws.finnhub.io?token=${encodeURIComponent(config.finnhubApiKey)}`);
      this.finnhubWs = ws;

      ws.onopen = () => {
        this.isConnectingFinnhub = false;
        for (const sym of this.finnhubRooms.keys()) {
          try {
            ws.send(JSON.stringify({ type: 'subscribe', symbol: sym }));
          } catch {}
        }
      };

      ws.onmessage = (event: MessageEvent) => {
        try {
          const raw = typeof event.data === 'string' ? event.data : event.data?.toString();
          if (!raw) return;
          const msg = JSON.parse(raw);
          if (msg.type === 'trade' && Array.isArray(msg.data)) {
            for (const t of msg.data) {
              if (t.s && typeof t.p === 'number') {
                const timestamp = Math.floor(t.t / 1000);
                // Extended-hours prints would distort the regular-session candle and quote
                if (isBeforeOpen('US', timestamp) || clampToSession('US', timestamp) !== timestamp) continue;
                RealtimeMarketService.applyTick({ symbol: t.s, price: t.p, timestamp });
                this.broadcastLiveTick(t.s, t.p, t.v || 0, timestamp, false);
              }
            }
          }
        } catch {}
      };

      ws.onerror = () => {};
      ws.onclose = () => {
        if (this.finnhubWs && this.finnhubWs !== ws) return; // already replaced
        this.finnhubWs = null;
        this.isConnectingFinnhub = false;
        if (this.finnhubRooms.size > 0) {
          setTimeout(() => this.ensureFinnhubWsConnected(), 5000).unref();
        }
      };
      settleOnFailure(ws);
    } catch {
      this.finnhubWs = null;
      this.isConnectingFinnhub = false;
    }
  }

  /** Converts a cumulative day volume into the amount traded since the previous update. */
  private static takeVolumeDelta(symbol: string, dayVolume: number): number {
    const key = RealtimeMarketService.canonicalizeSymbol(symbol);
    const previous = this.lastDayVolume.get(key);
    if (dayVolume > 0) this.lastDayVolume.set(key, dayVolume);
    return previous !== undefined && dayVolume > previous ? dayVolume - previous : 0;
  }

  private static async seedFormingCandle(symbol: string, interval: string): Promise<void> {
    const roomName = `chart:${symbol}:${interval}`;
    this.seedingRooms.add(roomName);
    try {
      const range = interval === '1w' || interval === '1mo' ? '1Y' : interval === '1d' ? '1M' : '1D';
      const history = await RealtimeMarketService.getLiveCandles(
        symbol, interval as CandleInterval, range, undefined, false
      );
      const last = history?.candles[history.candles.length - 1];
      if (last && history?.status !== 'SIMULATED' && this.getSubscriberCount(roomName) > 0) {
        const { timestamp, ...ohlcv } = last;
        this.formingCandles.set(roomName, { time: timestamp, ...ohlcv });
      }
    } catch {
      // Ticks will start a fresh candle instead
    } finally {
      this.seedingRooms.delete(roomName);
    }
  }

  /**
   * Universal broadcast for live tick updates across symbol interval rooms.
   * `volume` is the quantity traded since the previous tick, not the day total.
   */
  public static broadcastLiveTick(
    symbol: string,
    price: number,
    volume: number = 0,
    timestamp: number = Math.floor(Date.now() / 1000),
    delayedFeed?: boolean
  ): void {
    const canonical = RealtimeMarketService.canonicalizeSymbol(symbol);
    const intervals = this.activeNonCrypto.get(canonical);
    if (!intervals || intervals.size === 0) return;

    const delayed = delayedFeed ?? this.isDelayed(canonical);
    const { exchange } = RealtimeMarketService.getMapping(canonical);
    if (isBeforeOpen(exchange, timestamp)) return; // pre-open auction prices are not candles
    const tradeTime = clampToSession(exchange, timestamp);

    for (const interval of intervals) {
      const roomName = `chart:${canonical}:${interval}`;
      if (this.seedingRooms.has(roomName)) continue;
      const currentCandle = this.formingCandles.get(roomName);
      if (currentCandle && tradeTime < currentCandle.time) continue; // older than the forming bar
      const agg = aggregateCandleTick(currentCandle, price, volume, tradeTime, interval);

      this.formingCandles.set(roomName, agg.candle);

      const payload: ChartTickPayload = {
        symbol: canonical,
        interval,
        time: agg.candle.time,
        open: agg.candle.open,
        high: agg.candle.high,
        low: agg.candle.low,
        close: agg.candle.close,
        volume: agg.candle.volume,
        delayed,
      };

      SocketService.getIO()?.to(roomName).emit('chart:tick', payload);
    }
  }

  /**
   * Poll a single non-crypto symbol and emit tick to its interval rooms
   */
  public static async pollSingleNonCrypto(symbol: string): Promise<void> {
    if (!this.activeNonCrypto.get(symbol)?.size) return;
    const quote = await RealtimeMarketService.getLiveQuote(symbol).catch(() => null);
    // Never draw simulated prices onto a real chart
    if (!quote || quote.status === 'SIMULATED') return;
    this.broadcastLiveTick(
      symbol,
      quote.price,
      this.takeVolumeDelta(symbol, quote.volume),
      Math.floor(Date.parse(quote.timestamp) / 1000),
      quote.status !== 'LIVE' && quote.status !== 'CLOSED'
    );
  }

  private static async pollActiveNonCrypto(): Promise<void> {
    if (this.isPollingNonCrypto) return;
    this.isPollingNonCrypto = true;
    try {
      const symbols = Array.from(this.activeNonCrypto.keys());
      await Promise.all(symbols.map((symbol) => this.pollSingleNonCrypto(symbol)));
    } finally {
      this.isPollingNonCrypto = false;
    }
  }

  // --- Cleanup ---

  private static cleanupEmptyRoom(roomName: string): void {
    const [, symbol, interval] = roomName.split(':');
    if (!symbol || !interval) return;
    this.formingCandles.delete(roomName); // it stops updating, so a later viewer must reseed

    const isCrypto = this.isCryptoSymbol(symbol);
    if (isCrypto) {
      this.unregisterCryptoStream(symbol, interval, roomName);
    } else {
      const mapping = RealtimeMarketService.getMapping(symbol);
      if (mapping.exchange === 'NSE' || mapping.exchange === 'BSE' || mapping.exchange === 'MCX') {
        AngelOneService.unsubscribe(symbol, roomName);
      } else if (mapping.exchange === 'US') {
        this.unregisterFinnhubStream(symbol, roomName);
      }
      this.unregisterNonCryptoStream(symbol, interval);
    }
  }

  /**
   * Reset all internal states (useful for Jest tests)
   */
  public static resetForTesting(): void {
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.nonCryptoPollTimer) {
      clearInterval(this.nonCryptoPollTimer);
      this.nonCryptoPollTimer = null;
    }
    if (this.binanceWs) {
      try {
        this.binanceWs.close();
      } catch {
        // ignore
      }
      this.binanceWs = null;
    }
    if (this.finnhubWs) {
      try {
        this.finnhubWs.close();
      } catch {}
      this.finnhubWs = null;
    }
    this.isConnectingWs = false;
    this.isConnectingFinnhub = false;
    this.reconnectDelay = 1000;
    this.activeWsUrl = config.binanceWsUrl;
    this.binanceStreamToRooms.clear();
    this.finnhubRooms.clear();
    this.activeNonCrypto.clear();
    this.roomSubscribers.clear();
    this.socketSubscriptions.clear();
    this.formingCandles.clear();
    this.seedingRooms.clear();
    this.lastDayVolume.clear();
    this.budgetGuard.reset();
  }
}
