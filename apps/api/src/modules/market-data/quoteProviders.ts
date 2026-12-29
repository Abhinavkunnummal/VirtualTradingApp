import { config } from '../../config';

/**
 * Thin clients for the public upstream market-data sources.
 * Quote requests are coalesced so that hundreds of watched symbols cost a handful of HTTP calls.
 */

const USER_AGENT = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)';

/** 2 decimals for normal prices; 6 significant digits below 1 so low-priced coins keep precision. */
export function roundPrice(value: number): number {
  if (!Number.isFinite(value)) return 0;
  return Math.abs(value) >= 1 || value === 0 ? Number(value.toFixed(2)) : Number(value.toPrecision(6));
}

/** Rounds a price change with the precision appropriate to the price it belongs to. */
export function roundChange(change: number, price: number): number {
  return Math.abs(price) >= 1 ? Number(change.toFixed(2)) : Number(change.toPrecision(6));
}

/**
 * Settles with `fallback` when `promise` takes longer than `ms`. Lookups are shared between
 * callers, so a single upstream call that never returns would otherwise block its symbol for good.
 */
export function withDeadline<T, F>(promise: Promise<T>, ms: number, fallback: F): Promise<T | F> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => resolve(fallback), ms);
    promise.then(resolve, reject).finally(() => clearTimeout(timer));
  });
}

/** Coalesces single-key lookups made close together into batched upstream requests. */
export class Batcher<T> {
  private pending = new Map<string, { promise: Promise<T | null>; resolve: (v: T | null) => void }>();
  private timer: NodeJS.Timeout | null = null;
  private lastRunAt = 0;

  constructor(
    private readonly run: (keys: string[]) => Promise<Map<string, T>>,
    private readonly maxSize: number,
    private readonly delayMs: number,
    /** Minimum gap between upstream calls; chunks run one at a time when set. */
    private readonly minGapMs = 0
  ) {}

  public load(key: string): Promise<T | null> {
    const existing = this.pending.get(key);
    if (existing) return existing.promise;
    let resolve!: (v: T | null) => void;
    const promise = new Promise<T | null>((r) => (resolve = r));
    this.pending.set(key, { promise, resolve });
    this.schedule();
    return promise;
  }

  private schedule(): void {
    if (this.timer) return;
    const wait = Math.max(this.delayMs, this.lastRunAt + this.minGapMs - Date.now());
    this.timer = setTimeout(() => this.flush(), wait);
  }

  private flush(): void {
    this.timer = null;
    do {
      const entries = Array.from(this.pending.entries()).slice(0, this.maxSize);
      if (entries.length === 0) return;
      for (const [key] of entries) this.pending.delete(key);
      this.lastRunAt = Date.now();
      this.run(entries.map(([key]) => key))
        .catch(() => new Map<string, T>())
        .then((results) => entries.forEach(([key, e]) => e.resolve(results.get(key) ?? null)));
    } while (this.pending.size > 0 && this.minGapMs === 0);
    if (this.pending.size > 0) this.schedule();
  }
}

// --- Binance -------------------------------------------------------------------------------

/**
 * data-api.binance.vision serves the same public spot data as api.binance.com but is not
 * geo-restricted; api.binance.com answers HTTP 451 to US-hosted servers (e.g. Render Oregon).
 */
const BINANCE_HOSTS = ['https://data-api.binance.vision', 'https://api.binance.com'];
let binanceHost = 0;
let binanceReachable = true;

export function isBinanceReachable(): boolean {
  return binanceReachable;
}

/** GET a public Binance endpoint, failing over between hosts. Null means an invalid request. */
export async function binanceGet(path: string, timeoutMs = 5000): Promise<any | null> {
  for (let attempt = 0; attempt < BINANCE_HOSTS.length; attempt++) {
    try {
      const res = await fetch(`${BINANCE_HOSTS[binanceHost]}${path}`, { signal: AbortSignal.timeout(timeoutMs) });
      if (res.ok) {
        binanceReachable = true;
        return await res.json();
      }
      if (res.status === 400) return null; // unknown symbol: another host will not help
    } catch {
      // try the next host
    }
    binanceHost = (binanceHost + 1) % BINANCE_HOSTS.length;
  }
  binanceReachable = false;
  throw new Error('Binance market data unreachable');
}

async function fetchBinanceTickers(symbols: string[]): Promise<Map<string, any>> {
  const query = encodeURIComponent(JSON.stringify(symbols));
  const rows = await binanceGet(`/api/v3/ticker/24hr?symbols=${query}`, 3000);
  if (Array.isArray(rows)) return new Map(rows.map((r) => [r.symbol as string, r]));
  if (symbols.length === 1) return new Map();
  // One unknown symbol rejects the whole batch, so bisect to isolate it.
  const mid = symbols.length >> 1;
  const halves = await Promise.all([
    fetchBinanceTickers(symbols.slice(0, mid)),
    fetchBinanceTickers(symbols.slice(mid)),
  ]);
  return new Map([...halves[0], ...halves[1]]);
}

const binanceBatcher = new Batcher<any>(fetchBinanceTickers, 100, 25);

/** 24h ticker for a pair such as BTCUSDT. */
export function getBinanceTicker(pair: string): Promise<any | null> {
  return binanceBatcher.load(pair.toUpperCase());
}

// --- Yahoo Finance -------------------------------------------------------------------------

export interface YahooQuote {
  price: number;
  change: number;
  changePercent: number;
  open: number;
  high: number;
  low: number;
  volume: number;
  currency: string;
  name?: string;
  timestamp: number;
  marketClosed: boolean;
}

/** Yahoo runs up to 15 minutes behind, so the final price appears some time after the bell. */
export const YAHOO_SETTLE_SECONDS = 20 * 60;

/** Reads the exchange's own trading period, which also covers holidays. */
function isYahooMarketClosed(meta: any, now: number): boolean {
  const period = meta?.currentTradingPeriod;
  const start = Number(period?.pre?.start ?? period?.regular?.start);
  const end = Number(period?.post?.end ?? period?.regular?.end);
  if (!(start > 0) || !(end > 0)) return false;
  return now < start || now >= end + YAHOO_SETTLE_SECONDS;
}

async function yahooGet(path: string, timeoutMs = 6000): Promise<any> {
  for (const host of ['query1', 'query2']) {
    try {
      const res = await fetch(`https://${host}.finance.yahoo.com${path}`, {
        headers: { 'User-Agent': USER_AGENT },
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (res.ok) return await res.json();
      if (res.status === 404 || res.status === 422) return null;
    } catch {
      // try the next host
    }
  }
  throw new Error('Yahoo Finance unreachable');
}

export function parseYahooMeta(
  meta: any,
  closes: (number | null)[] = [],
  now = Math.floor(Date.now() / 1000)
): YahooQuote | null {
  const price = Number(meta?.regularMarketPrice);
  if (!(price > 0)) return null;
  // previousClose is unreliable for futures, so derive the change from the reported percentage.
  const percent = Number(meta.regularMarketChangePercent);
  const prevClose = Number.isFinite(percent) && meta.regularMarketChangePercent != null
    ? price / (1 + percent / 100)
    : Number(meta.previousClose ?? meta.chartPreviousClose ?? price);
  const change = price - prevClose;
  return {
    price,
    change,
    changePercent: prevClose > 0 ? (change / prevClose) * 100 : 0,
    // The batch endpoint has no open; the session's first intraday close is the nearest value.
    open: Number(closes.find((c) => c != null) ?? prevClose),
    high: Number(meta.regularMarketDayHigh ?? price),
    low: Number(meta.regularMarketDayLow ?? price),
    volume: Number(meta.regularMarketVolume ?? 0),
    currency: meta.currency || 'USD',
    name: meta.longName || meta.shortName,
    timestamp: Number(meta.regularMarketTime) || now,
    marketClosed: isYahooMarketClosed(meta, now),
  };
}

const yahooBatcher = new Batcher<YahooQuote>(async (symbols) => {
  const query = symbols.map(encodeURIComponent).join(',');
  const json = await yahooGet(`/v7/finance/spark?symbols=${query}&range=1d&interval=5m`);
  const out = new Map<string, YahooQuote>();
  for (const row of json?.spark?.result ?? []) {
    const body = row?.response?.[0];
    const quote = parseYahooMeta(body?.meta, body?.indicators?.quote?.[0]?.close);
    if (quote) out.set(row.symbol, quote);
  }
  return out;
}, 20, 40);

export function getYahooQuote(yahooSymbol: string): Promise<YahooQuote | null> {
  return yahooBatcher.load(yahooSymbol);
}

/** Raw chart result. `window` is either a named range or explicit unix-second bounds. */
export async function getYahooChart(
  yahooSymbol: string,
  interval: string,
  window: { range: string } | { from: number; to: number }
): Promise<any | null> {
  const bounds = 'range' in window
    ? `range=${window.range}`
    : `period1=${Math.floor(window.from)}&period2=${Math.floor(window.to)}`;
  const json = await yahooGet(
    `/v8/finance/chart/${encodeURIComponent(yahooSymbol)}?interval=${interval}&${bounds}`,
    8000
  );
  return json?.chart?.result?.[0] ?? null;
}

// --- MCX conversion ------------------------------------------------------------------------

/** MCX contract units expressed in the unit the USD benchmark is quoted in. */
const MCX_UNITS: Record<string, number> = {
  'GC=F': 10 / 31.1034768, // USD per troy ounce -> per 10 g
  'SI=F': 1000 / 31.1034768, // USD per troy ounce -> per kg
  'CL=F': 1, // per barrel
  'NG=F': 1, // per mmBtu
};

let usdInr: { rate: number; expiresAt: number } | null = null;

/**
 * Factor turning a USD benchmark future into the INR unit MCX quotes in.
 * Excludes import duty, so results sit below real MCX prices; Angel One supplies those.
 */
export async function getMcxFactor(yahooSymbol: string): Promise<number | null> {
  const unit = MCX_UNITS[yahooSymbol];
  if (!unit) return null;
  if (!usdInr || Date.now() > usdInr.expiresAt) {
    const fx = await getYahooQuote('INR=X');
    if (fx) usdInr = { rate: fx.price, expiresAt: Date.now() + 10 * 60 * 1000 };
  }
  return usdInr ? unit * usdInr.rate : null;
}

// --- AMFI mutual fund NAVs -----------------------------------------------------------------

export interface NavPoint {
  timestamp: number;
  nav: number;
}

const navCache = new Map<string, { data: NavPoint[]; expiresAt: number }>();

/** Published daily NAV history, oldest first. */
export async function getNavHistory(schemeCode: string): Promise<NavPoint[]> {
  const cached = navCache.get(schemeCode);
  if (cached && Date.now() < cached.expiresAt) return cached.data;
  try {
    const res = await fetch(`https://api.mfapi.in/mf/${encodeURIComponent(schemeCode)}`, {
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) return cached?.data ?? [];
    const json = (await res.json()) as any;
    const data: NavPoint[] = (json?.data ?? [])
      .map((row: any) => {
        const [d, m, y] = String(row.date).split('-').map(Number);
        return { timestamp: Date.UTC(y, m - 1, d) / 1000, nav: Number(row.nav) };
      })
      .filter((p: NavPoint) => p.nav > 0 && Number.isFinite(p.timestamp))
      .sort((a: NavPoint, b: NavPoint) => a.timestamp - b.timestamp);
    if (navCache.size > 200) navCache.clear();
    navCache.set(schemeCode, { data, expiresAt: Date.now() + 60 * 60 * 1000 });
    return data;
  } catch {
    return cached?.data ?? [];
  }
}

// --- Finnhub -------------------------------------------------------------------------------

const FINNHUB_CALLS_PER_MINUTE = 55; // the free tier rejects calls past 60
let finnhubCalls: number[] = [];

/** Real-time US quote; null when no key is configured or the quota is exhausted. */
export async function getFinnhubQuote(symbol: string): Promise<any | null> {
  if (!config.finnhubApiKey) return null;
  const now = Date.now();
  finnhubCalls = finnhubCalls.filter((t) => now - t < 60 * 1000);
  if (finnhubCalls.length >= FINNHUB_CALLS_PER_MINUTE) return null;
  finnhubCalls.push(now);
  const url = `https://finnhub.io/api/v1/quote?symbol=${encodeURIComponent(symbol)}&token=${config.finnhubApiKey}`;
  const res = await fetch(url, { signal: AbortSignal.timeout(3500) });
  if (!res.ok) return null;
  const data = (await res.json()) as any;
  return data && data.c > 0 ? data : null;
}
