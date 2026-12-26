import crypto from 'crypto';
import { config } from '../../config';
import { Batcher } from './quoteProviders';
import { settleOnFailure } from './socketGuard';

export interface AngelOneQuoteTick {
  token: string;
  symbol: string;
  exchange: 'NSE' | 'BSE' | 'MCX';
  price: number;
  volume: number; // cumulative day volume
  timestamp: number; // Unix seconds
  open?: number;
  high?: number;
  low?: number;
  prevClose?: number;
}

export interface AngelOneQuote {
  price: number;
  change: number;
  changePercent: number;
  open: number;
  high: number;
  low: number;
  volume: number;
  bid?: number;
  ask?: number;
  timestamp: number;
}

type AngelExchange = 'NSE' | 'BSE' | 'MCX';

interface TokenInfo {
  token: string;
  exchange: AngelExchange;
  exchType: number;
}

const EXCH_TYPE: Record<AngelExchange, number> = { NSE: 1, BSE: 3, MCX: 5 };
const MASTER_URL = 'https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json';
const IST_OFFSET = 19800;

/** Renamed listings and app-specific names -> the name used in Angel One's scrip master. */
const SYMBOL_ALIASES: Record<string, string> = {
  'TATAMOTORS': 'TMPV',
  'ZOMATO': 'ETERNAL',
  'GOLD 1KG': 'GOLD',
  'GOLDFUT': 'GOLD',
  'SILVER 30KG': 'SILVER',
  'SILVERFUT': 'SILVER',
  'CRUDE': 'CRUDEOIL',
  'CRUDEOILFUT': 'CRUDEOIL',
  'NATGASFUT': 'NATURALGAS',
};

export interface AngelOneHistoricalCandle {
  timestamp: number;
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

export type AngelOneTickListener = (tick: AngelOneQuoteTick) => void;

/**
 * Generate standard RFC 6238 TOTP using Node.js built-in crypto
 */
export function generateTOTP(secretBase32: string, step = 30): string {
  if (!secretBase32) return '';
  const clean = secretBase32.replace(/[\s=-]/g, '').toUpperCase();
  const base32chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = '';
  for (let i = 0; i < clean.length; i++) {
    const val = base32chars.indexOf(clean.charAt(i));
    if (val >= 0) bits += val.toString(2).padStart(5, '0');
  }
  const keyBytes: number[] = [];
  for (let i = 0; i + 8 <= bits.length; i += 8) {
    keyBytes.push(parseInt(bits.substr(i, 8), 2));
  }
  const epoch = Math.floor(Date.now() / 1000);
  const timeStep = Math.floor(epoch / step);
  const timeBuf = Buffer.alloc(8);
  timeBuf.writeBigInt64BE(BigInt(timeStep));

  const hmac = crypto.createHmac('sha1', Buffer.from(keyBytes));
  hmac.update(timeBuf);
  const digest = hmac.digest();

  const offset = digest[digest.length - 1] & 0xf;
  const code =
    ((digest[offset] & 0x7f) << 24) |
    ((digest[offset + 1] & 0xff) << 16) |
    ((digest[offset + 2] & 0xff) << 8) |
    (digest[offset + 3] & 0xff);
  return (code % 1000000).toString().padStart(6, '0');
}

/**
 * Static tokens for popular instruments, used until the daily scrip master has loaded.
 * MCX is deliberately absent: futures tokens change with every contract expiry.
 */
const KNOWN_TOKENS: Record<string, { token: string; exchange: 'NSE' | 'BSE' | 'MCX'; exchType: number }> = {
  // NSE Equities (exchType 1)
  'RELIANCE': { token: '2885', exchange: 'NSE', exchType: 1 },
  'TCS': { token: '11536', exchange: 'NSE', exchType: 1 },
  'INFY': { token: '1594', exchange: 'NSE', exchType: 1 },
  'HDFCBANK': { token: '1333', exchange: 'NSE', exchType: 1 },
  'ICICIBANK': { token: '4963', exchange: 'NSE', exchType: 1 },
  'SBIN': { token: '3045', exchange: 'NSE', exchType: 1 },
  'BHARTIARTL': { token: '10604', exchange: 'NSE', exchType: 1 },
  'ITC': { token: '1660', exchange: 'NSE', exchType: 1 },
  'KOTAKBANK': { token: '1922', exchange: 'NSE', exchType: 1 },
  'LT': { token: '11483', exchange: 'NSE', exchType: 1 },
  'TATAMOTORS': { token: '3456', exchange: 'NSE', exchType: 1 },
  'BAJFINANCE': { token: '317', exchange: 'NSE', exchType: 1 },
  'MARUTI': { token: '10999', exchange: 'NSE', exchType: 1 },
  'SUNPHARMA': { token: '3351', exchange: 'NSE', exchType: 1 },
  'TITAN': { token: '3506', exchange: 'NSE', exchType: 1 },
  'WIPRO': { token: '3787', exchange: 'NSE', exchType: 1 },
  'TATASTEEL': { token: '3499', exchange: 'NSE', exchType: 1 },
  'AXISBANK': { token: '5900', exchange: 'NSE', exchType: 1 },
  'YESBANK': { token: '11915', exchange: 'NSE', exchType: 1 },
  'IDEA': { token: '14366', exchange: 'NSE', exchType: 1 },
  'KNRCON': { token: '15283', exchange: 'NSE', exchType: 1 },
  'JIOFIN': { token: '18143', exchange: 'NSE', exchType: 1 },
  'ADANIENT': { token: '25', exchange: 'NSE', exchType: 1 },
  'ADANIPORTS': { token: '15083', exchange: 'NSE', exchType: 1 },

  // NSE Indices
  'NIFTY 50': { token: '99926000', exchange: 'NSE', exchType: 1 },
  'NIFTY': { token: '99926000', exchange: 'NSE', exchType: 1 },
  'BANKNIFTY': { token: '99926009', exchange: 'NSE', exchType: 1 },
  'FINNIFTY': { token: '99926037', exchange: 'NSE', exchType: 1 },

  // BSE Equities & Indices (exchType 3)
  'SENSEX': { token: '99919000', exchange: 'BSE', exchType: 3 },
  '500325': { token: '500325', exchange: 'BSE', exchType: 3 }, // RELIANCE on BSE
  '500180': { token: '500180', exchange: 'BSE', exchType: 3 }, // HDFCBANK on BSE
  '500112': { token: '500112', exchange: 'BSE', exchType: 3 }, // SBIN on BSE
  '532648': { token: '532648', exchange: 'BSE', exchType: 3 }, // YESBANK on BSE
  '532822': { token: '532822', exchange: 'BSE', exchType: 3 }, // IDEA on BSE
  '543940': { token: '543940', exchange: 'BSE', exchType: 3 }, // JIOFIN on BSE
  '532942': { token: '532942', exchange: 'BSE', exchType: 3 }, // KNRCON on BSE
};

export class AngelOneService {
  private static jwtToken: string | null = null;
  private static refreshToken: string | null = null;
  private static feedToken: string | null = null;
  private static tokenExpiresAt: number = 0;
  private static isLoggingIn: boolean = false;

  private static ws: WebSocket | null = null;
  private static isConnectingWs: boolean = false;
  private static reconnectTimer: NodeJS.Timeout | null = null;
  private static reconnectDelay: number = 1000;
  private static pingInterval: NodeJS.Timeout | null = null;

  // Active feeds, keyed by "exchType:token" because token numbers repeat across exchanges
  private static subscriptions = new Map<string, { info: TokenInfo; viewers: Map<string, string> }>();
  private static symbolToToken = new Map<string, TokenInfo>();

  private static listeners: Set<AngelOneTickListener> = new Set();
  private static masterLoadedAt = 0;
  private static masterLoading = false;
  private static nextLoginAt = 0;
  private static lastAuthError: { timestamp: string; status?: number; message?: string; raw?: any } | null = null;

  public static getLastAuthError() {
    return this.lastAuthError;
  }

  public static readonly SUBSCRIPTION_CAP = 500;

  static {
    // Populate known tokens into fast lookups
    for (const [sym, info] of Object.entries(KNOWN_TOKENS)) {
      this.symbolToToken.set(sym.toUpperCase(), info);
    }
  }

  public static isConfigured(): boolean {
    return Boolean(
      config.angelOneApiKey &&
      config.angelOneClientCode &&
      config.angelOnePin &&
      config.angelOneTotpSecret
    );
  }

  public static isConnected(): boolean {
    return Boolean(this.ws && this.ws.readyState === WebSocket.OPEN && this.jwtToken);
  }

  public static async init(): Promise<boolean> {
    if (!this.isConfigured()) return false;
    const [ok] = await Promise.all([this.ensureLoggedIn(), this.loadScripMaster()]);
    // Keep the session alive: retries failed logins, renews expiring tokens, refreshes contracts
    if (!this.keepAliveTimer) {
      this.keepAliveTimer = setInterval(() => {
        this.ensureLoggedIn().catch(() => false);
        this.loadScripMaster().catch(() => undefined);
      }, 60 * 1000);
      this.keepAliveTimer.unref();
    }
    return ok;
  }

  private static keepAliveTimer: NodeJS.Timeout | null = null;

  /** True when an authenticated REST session is available right now. */
  public static hasSession(): boolean {
    return Boolean(this.jwtToken && Date.now() < this.tokenExpiresAt);
  }

  /**
   * Streams the ~45 MB scrip master, keeping only cash equities, indices and MCX futures.
   * It is parsed record by record because loading it whole would exhaust a 512 MB server.
   */
  private static async loadScripMaster(): Promise<void> {
    if (this.masterLoading || Date.now() - this.masterLoadedAt < 12 * 60 * 60 * 1000) return;
    this.masterLoading = true;
    try {
      const res = await fetch(MASTER_URL, { signal: AbortSignal.timeout(120000) });
      if (!res.ok || !res.body) throw new Error(`HTTP ${res.status}`);
      const decoder = new TextDecoder();
      let buffer = '';
      let records: any[] = [];
      const kept: any[] = [];
      const takeRecords = () => {
        let start = buffer.indexOf('{');
        let endIdx = buffer.indexOf('}', start);
        while (start >= 0 && endIdx >= 0) {
          records.push(JSON.parse(buffer.slice(start, endIdx + 1)));
          start = buffer.indexOf('{', endIdx);
          if (start < 0) {
            buffer = '';
            return;
          }
          endIdx = buffer.indexOf('}', start);
        }
        if (start > 0) buffer = buffer.slice(start);
      };
      for await (const chunk of res.body as any) {
        buffer += decoder.decode(chunk, { stream: true });
        takeRecords();
        kept.push(...records.filter((r) => this.isWantedScrip(r)));
        records = [];
      }
      if (kept.length === 0) throw new Error('no usable records');
      this.ingestScrips(kept);
      this.masterLoadedAt = Date.now();
      console.log(`[AngelOne] Loaded ${kept.length} instrument tokens from the scrip master.`);
    } catch (e) {
      // Retry in 10 minutes; the static tokens keep popular symbols working meanwhile
      this.masterLoadedAt = Date.now() - 12 * 60 * 60 * 1000 + 10 * 60 * 1000;
      console.warn('[AngelOne] Scrip master load failed:', (e as Error).message);
    } finally {
      this.masterLoading = false;
    }
  }

  private static isWantedScrip(r: any): boolean {
    if (r.exch_seg === 'NSE') return r.instrumenttype === 'AMXIDX' || /-(EQ|BE|BZ|SM|ST)$/.test(r.symbol);
    if (r.exch_seg === 'BSE') return r.instrumenttype === 'AMXIDX' || r.instrumenttype === '';
    return r.exch_seg === 'MCX' && r.instrumenttype === 'FUTCOM';
  }

  /** Registers scrip master records; for MCX the nearest unexpired future represents the commodity. */
  public static ingestScrips(records: any[], now = Date.now()): void {
    const nearestExpiry = new Map<string, number>();
    const nseEquities = new Set<string>();
    for (const r of records) {
      if (!this.isWantedScrip(r)) continue;
      const exchange = r.exch_seg as AngelExchange;
      const info: TokenInfo = { token: String(r.token), exchange, exchType: EXCH_TYPE[exchange] };
      const name = String(r.name).toUpperCase();

      if (exchange === 'MCX') {
        const expiry = Date.parse(`${String(r.expiry).replace(/^(\d{2})([A-Z]{3})(\d{4})$/, '$1 $2 $3')} 23:30 GMT+0530`);
        if (!(expiry > now) || expiry >= (nearestExpiry.get(name) ?? Infinity)) continue;
        nearestExpiry.set(name, expiry);
        this.symbolToToken.set(name, info);
        this.symbolToToken.set(`MCX:${name}`, info);
        continue;
      }

      const isIndex = r.instrumenttype === 'AMXIDX';
      const symbol = isIndex ? name : String(r.symbol).toUpperCase().replace(/-(EQ|BE|BZ|SM|ST)$/, '');
      this.symbolToToken.set(`${exchange}:${symbol}`, info);
      if (exchange === 'NSE') {
        nseEquities.add(symbol);
        this.symbolToToken.set(symbol, info);
        if (symbol === 'NIFTY') this.symbolToToken.set('NIFTY 50', info);
      } else {
        this.symbolToToken.set(info.token, info); // BSE scrips are also known by numeric code
        if (!nseEquities.has(symbol) && this.symbolToToken.get(symbol)?.exchange !== 'NSE') {
          this.symbolToToken.set(symbol, info);
        }
      }
    }
  }

  public static addTickListener(listener: AngelOneTickListener): void {
    this.listeners.add(listener);
  }

  public static removeTickListener(listener: AngelOneTickListener): void {
    this.listeners.delete(listener);
  }

  /**
   * Login using SmartAPI partner auth with TOTP
   */
  public static async login(): Promise<boolean> {
    if (!this.isConfigured()) return false;
    if (this.isLoggingIn || Date.now() < this.nextLoginAt) return false;

    this.isLoggingIn = true;
    this.nextLoginAt = Date.now() + 30 * 1000;
    try {
      const totp = generateTOTP(config.angelOneTotpSecret);
      const url = 'https://apiconnect.angelone.in/rest/auth/angelbroking/user/v1/loginByPassword';

      const res = await fetch(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-UserType': 'USER',
          'X-SourceID': 'WEB',
          'X-ClientLocalIP': '127.0.0.1',
          'X-ClientPublicIP': '127.0.0.1',
          'X-MACAddress': '00:00:00:00:00:00',
          'X-PrivateKey': config.angelOneApiKey,
        },
        body: JSON.stringify({
          clientcode: config.angelOneClientCode,
          password: config.angelOnePin,
          totp,
        }),
        signal: AbortSignal.timeout(10000),
      });

      const text = await res.text();
      let json: any = null;
      try {
        json = JSON.parse(text);
      } catch {
        console.warn(`[AngelOne] Auth HTTP ${res.status}: non-JSON response (${text.slice(0, 120)})`);
      }

      if (res.ok && json) {
        if (json?.status && json?.data?.jwtToken) {
          this.jwtToken = json.data.jwtToken.startsWith('Bearer ')
            ? json.data.jwtToken
            : `Bearer ${json.data.jwtToken}`;
          this.refreshToken = json.data.refreshToken;
          this.feedToken = json.data.feedToken;
          // Tokens valid for ~24h; refresh after 20h
          this.tokenExpiresAt = Date.now() + 20 * 60 * 60 * 1000;
          this.lastAuthError = null;
          console.log('[AngelOne] Successfully authenticated SmartAPI session.');
          return true;
        } else {
          const errMsg = json?.message || json?.errorcode || 'Invalid credentials';
          this.lastAuthError = {
            timestamp: new Date().toISOString(),
            status: res.status,
            message: errMsg,
            raw: json,
          };
          this.nextLoginAt = Date.now() + 15 * 60 * 1000; // repeated rejections can lock the account
          console.warn('[AngelOne] Authentication rejected:', errMsg);
        }
      } else if (!res.ok) {
        const errMsg = json?.message || text.slice(0, 120);
        this.lastAuthError = {
          timestamp: new Date().toISOString(),
          status: res.status,
          message: errMsg,
        };
        console.warn(`[AngelOne] Auth failed HTTP ${res.status}: ${errMsg}`);
      }
    } catch (e) {
      this.lastAuthError = {
        timestamp: new Date().toISOString(),
        message: (e as Error).message,
      };
      console.warn('[AngelOne] Authentication request failed:', (e as Error).message);
    } finally {
      this.isLoggingIn = false;
    }
    return false;
  }

  public static async ensureLoggedIn(): Promise<boolean> {
    if (!this.isConfigured()) return false;
    if (this.jwtToken && Date.now() < this.tokenExpiresAt) {
      return true;
    }
    return await this.login();
  }

  /**
   * Resolve an instrument to Angel One symbolToken & exchange
   */
  public static resolveToken(rawSymbol: string): { token: string; exchange: 'NSE' | 'BSE' | 'MCX'; exchType: number } | null {
    const raw = rawSymbol.toUpperCase().trim();
    const prefix = raw.match(/^(NSE|BSE|MCX):/)?.[0] ?? (raw.endsWith('.BO') ? 'BSE:' : '');
    const clean = raw.replace(/^(NSE|BSE|MCX):/, '').replace(/\.(NS|BO)$/, '');
    const name = SYMBOL_ALIASES[clean] || clean;
    return this.symbolToToken.get(`${prefix}${name}`) || this.symbolToToken.get(clean) || null;
  }

  /**
   * Connect to SmartAPI SmartWebSocketV2
   */
  public static async connectWebSocket(): Promise<void> {
    if (!this.isConfigured()) return;
    if (this.ws && (this.ws.readyState === WebSocket.OPEN || this.ws.readyState === WebSocket.CONNECTING)) {
      return;
    }

    const authed = await this.ensureLoggedIn();
    if (!authed || !this.jwtToken) {
      if (this.subscriptions.size > 0) {
        this.scheduleReconnect();
      }
      return;
    }

    this.isConnectingWs = true;
    try {
      const cleanJwt = this.jwtToken.replace(/^Bearer\s+/i, '');
      const wsUrl = `wss://smartapisocket.angelone.in/smart-stream?clientCode=${encodeURIComponent(config.angelOneClientCode)}&feedToken=${encodeURIComponent(this.feedToken || '')}&apiKey=${encodeURIComponent(config.angelOneApiKey)}`;

      const ws = new WebSocket(wsUrl, {
        headers: {
          'Authorization': this.jwtToken,
          'x-api-key': config.angelOneApiKey,
          'x-client-code': config.angelOneClientCode,
          'x-feed-token': this.feedToken || '',
        },
      } as any);
      // Binary frames default to Blob, which cannot be decoded synchronously
      ws.binaryType = 'arraybuffer';

      this.ws = ws;

      ws.onopen = () => {
        this.isConnectingWs = false;
        this.reconnectDelay = 1000;
        console.log('[AngelOne] SmartStream V2 WebSocket connected.');

        // Re-subscribe any existing active viewers
        this.resubscribeActiveTokens();

        // 30s heartbeat ping
        if (this.pingInterval) clearInterval(this.pingInterval);
        this.pingInterval = setInterval(() => {
          if (ws.readyState === WebSocket.OPEN) {
            try {
              ws.send('ping');
            } catch {}
          }
        }, 30000);
      };

      ws.onmessage = (event: MessageEvent) => {
        this.handleMessage(event.data);
      };

      ws.onerror = (err: any) => {
        console.warn('[AngelOne] SmartStream WebSocket error:', err?.message || 'Connection error');
      };

      ws.onclose = () => {
        if (this.ws && this.ws !== ws) return; // already replaced by a newer connection
        this.ws = null;
        this.isConnectingWs = false;
        if (this.pingInterval) {
          clearInterval(this.pingInterval);
          this.pingInterval = null;
        }
        if (this.subscriptions.size > 0) {
          this.scheduleReconnect();
        }
      };
      settleOnFailure(ws);
    } catch (e) {
      this.ws = null;
      this.isConnectingWs = false;
      this.scheduleReconnect();
    }
  }

  private static scheduleReconnect(): void {
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    const delay = Math.min(this.reconnectDelay, 30000);
    this.reconnectDelay = Math.min(this.reconnectDelay * 2, 30000);

    this.reconnectTimer = setTimeout(async () => {
      this.reconnectTimer = null;
      await this.ensureLoggedIn();
      this.connectWebSocket();
    }, delay);
  }

  private static readonly feedKey = (info: TokenInfo) => `${info.exchType}:${info.token}`;

  /**
   * Subscribe an active instrument room to live tick feed
   */
  public static subscribe(symbol: string, roomKey: string): void {
    const info = this.resolveToken(symbol);
    if (!info) return;

    const key = this.feedKey(info);
    const existing = this.subscriptions.get(key);
    if (existing) {
      existing.viewers.set(roomKey, symbol.toUpperCase());
      return;
    }
    if (this.subscriptions.size >= this.SUBSCRIPTION_CAP) {
      console.warn(`[AngelOne] Subscription cap (${this.SUBSCRIPTION_CAP}) reached. Dropping subscription for ${symbol}`);
      return;
    }
    this.subscriptions.set(key, { info, viewers: new Map([[roomKey, symbol.toUpperCase()]]) });
    this.sendSubscriptionFrame([info], 1); // 1 = Subscribe
    if (!this.isConnected()) {
      this.connectWebSocket();
    }
  }

  /**
   * Unsubscribe when viewer leaves
   */
  public static unsubscribe(symbol: string, roomKey: string): void {
    // Search by room: the symbol's token may have changed since it was subscribed
    for (const [key, sub] of this.subscriptions) {
      if (sub.viewers.get(roomKey) !== symbol.toUpperCase()) continue;
      sub.viewers.delete(roomKey);
      if (sub.viewers.size > 0) continue;
      this.subscriptions.delete(key);
      this.sendSubscriptionFrame([sub.info], 0); // 0 = Unsubscribe
    }

    // If no tokens subscribed, gracefully close socket
    if (this.subscriptions.size === 0 && this.ws) {
      const ws = this.ws;
      this.ws = null;
      if (this.pingInterval) {
        clearInterval(this.pingInterval);
        this.pingInterval = null;
      }
      try {
        ws.close();
      } catch {}
    }
  }

  private static sendSubscriptionFrame(tokens: Array<{ token: string; exchType: number }>, action: 1 | 0): void {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return;

    // Group by exchangeType
    const grouped = new Map<number, string[]>();
    for (const t of tokens) {
      if (!grouped.has(t.exchType)) grouped.set(t.exchType, []);
      grouped.get(t.exchType)!.push(t.token);
    }

    const tokenList = Array.from(grouped.entries()).map(([exchangeType, tokenArr]) => ({
      exchangeType,
      tokens: tokenArr,
    }));

    const frame = {
      correlationID: `stream_${Date.now().toString().slice(-6)}`,
      action, // 1 = Subscribe, 0 = Unsubscribe
      params: {
        mode: 2, // 2 = Quote (LTP, day volume and OHLC); 1 would send LTP only
        tokenList,
      },
    };

    try {
      this.ws.send(JSON.stringify(frame));
    } catch {}
  }

  private static resubscribeActiveTokens(): void {
    const tokens = Array.from(this.subscriptions.values(), (s) => s.info);
    if (tokens.length > 0) {
      this.sendSubscriptionFrame(tokens, 1);
    }
  }

  /**
   * Parse SmartStream V2 binary frame (51 bytes for LTP mode, 123 for Quote mode).
   * Prices are little-endian int64 in paise.
   */
  public static handleMessage(data: any): void {
    if (typeof data === 'string') {
      if (data !== 'pong') console.warn('[AngelOne] SmartStream notice:', data.slice(0, 200));
      return;
    }
    const buffer: Buffer = Buffer.isBuffer(data) ? data : Buffer.from(data);
    if (buffer.length < 51) return;

    const exchType = buffer.readUInt8(1);
    const token = buffer.toString('utf8', 2, 27).split('\0')[0].trim();
    const subscription = this.subscriptions.get(`${exchType}:${token}`);
    const price = Number(buffer.readBigInt64LE(43)) / 100;
    if (!subscription || !(price > 0)) return;

    const exchangeMs = Number(buffer.readBigInt64LE(35));
    const timestamp = Math.floor((exchangeMs > 0 ? exchangeMs : Date.now()) / 1000);
    const hasQuote = buffer.length >= 123;
    const paise = (offset: number) => (hasQuote ? Number(buffer.readBigInt64LE(offset)) / 100 : undefined);

    // Several app symbols can share one token (GOLD, GOLD 1KG), so notify each of them
    for (const symbol of new Set(subscription.viewers.values())) {
      const tick: AngelOneQuoteTick = {
        token,
        symbol,
        exchange: subscription.info.exchange,
        price: Number(price.toFixed(2)),
        volume: hasQuote ? Number(buffer.readBigInt64LE(67)) : 0,
        timestamp,
        open: paise(91),
        high: paise(99),
        low: paise(107),
        prevClose: paise(115),
      };
      for (const listener of this.listeners) {
        try {
          listener(tick);
        } catch {}
      }
    }
  }

  private static requestHeaders(): Record<string, string> {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Authorization': this.jwtToken || '',
      'X-PrivateKey': config.angelOneApiKey,
      'X-UserType': 'USER',
      'X-SourceID': 'WEB',
      'X-ClientLocalIP': '127.0.0.1',
      'X-ClientPublicIP': '127.0.0.1',
      'X-MACAddress': '00:00:00:00:00:00',
    };
  }

  /** The quote API accepts 50 tokens per call at one call per second. */
  private static quoteBatcher = new Batcher<AngelOneQuote>(
    (keys) => AngelOneService.fetchQuotes(keys), 50, 50, 1000
  );

  /** Real-time snapshot over REST; null when the instrument or session is unavailable. */
  public static async getQuote(symbol: string): Promise<AngelOneQuote | null> {
    const info = this.resolveToken(symbol);
    if (!info || !this.hasSession()) return null;
    return this.quoteBatcher.load(`${info.exchange}:${info.token}`);
  }

  private static async fetchQuotes(keys: string[]): Promise<Map<string, AngelOneQuote>> {
    const exchangeTokens: Record<string, string[]> = {};
    for (const key of keys) {
      const [exchange, token] = key.split(':');
      (exchangeTokens[exchange] ||= []).push(token);
    }
    const res = await fetch('https://apiconnect.angelone.in/rest/secure/angelbroking/market/v1/quote/', {
      method: 'POST',
      headers: this.requestHeaders(),
      body: JSON.stringify({ mode: 'FULL', exchangeTokens }),
      signal: AbortSignal.timeout(5000),
    });
    if (res.status === 401 || res.status === 403) this.jwtToken = null; // renewed by the keep-alive
    const json = (await res.json()) as any;
    const out = new Map<string, AngelOneQuote>();
    for (const q of json?.data?.fetched ?? []) {
      const price = Number(q.ltp);
      if (!(price > 0)) continue;
      const tradedAt = Date.parse(`${String(q.exchFeedTime || '').replace(/-/g, ' ')} GMT+0530`);
      out.set(`${q.exchange}:${q.symbolToken}`, {
        price,
        change: Number(q.netChange) || 0,
        changePercent: Number(q.percentChange) || 0,
        open: Number(q.open) || price,
        high: Number(q.high) || price,
        low: Number(q.low) || price,
        volume: Number(q.tradeVolume) || 0,
        bid: Number(q.depth?.buy?.[0]?.price) || undefined,
        ask: Number(q.depth?.sell?.[0]?.price) || undefined,
        timestamp: Math.floor((Number.isFinite(tradedAt) ? tradedAt : Date.now()) / 1000),
      });
    }
    return out;
  }

  /**
   * Fetch historical candles in chunks from Angel One
   */
  public static async fetchHistoricalCandles(
    symbol: string,
    interval: string,
    fromTimestamp: number,
    toTimestamp: number
  ): Promise<AngelOneHistoricalCandle[] | null> {
    if (!this.isConfigured()) return null;
    const authed = await this.ensureLoggedIn();
    if (!authed || !this.jwtToken) return null;

    const tokenInfo = this.resolveToken(symbol);
    if (!tokenInfo) return null;

    // Angel One interval name and the most days it returns per request
    const intervals: Record<string, [string, number]> = {
      '1m': ['ONE_MINUTE', 30],
      '5m': ['FIVE_MINUTE', 100],
      '15m': ['FIFTEEN_MINUTE', 200],
      '30m': ['THIRTY_MINUTE', 200],
      '1h': ['ONE_HOUR', 400],
      '1d': ['ONE_DAY', 2000],
    };
    if (!intervals[interval]) return null;
    const [smartInterval, maxDays] = intervals[interval];
    const chunkSeconds = maxDays * 86400;
    // The API reads and writes exchange-local (IST) times
    const toIst = (ts: number) =>
      new Date((ts + IST_OFFSET) * 1000).toISOString().replace('T', ' ').substring(0, 16);

    const allCandles: AngelOneHistoricalCandle[] = [];
    let currentFrom = fromTimestamp;

    while (currentFrom < toTimestamp) {
      const currentTo = Math.min(currentFrom + chunkSeconds, toTimestamp);
      const fromStr = toIst(currentFrom);
      const toStr = toIst(currentTo);

      try {
        const url = 'https://apiconnect.angelone.in/rest/secure/angelbroking/historical/v1/getCandleData';
        const res = await fetch(url, {
          method: 'POST',
          headers: this.requestHeaders(),
          body: JSON.stringify({
            exchange: tokenInfo.exchange,
            symboltoken: tokenInfo.token,
            interval: smartInterval,
            fromdate: fromStr,
            todate: toStr,
          }),
          signal: AbortSignal.timeout(6000),
        });

        if (res.ok) {
          const json = (await res.json()) as any;
          if (json?.status && Array.isArray(json?.data)) {
            for (const item of json.data) {
              // item format: [timestampStr, open, high, low, close, volume]
              const ts = Math.floor(new Date(item[0]).getTime() / 1000);
              allCandles.push({
                timestamp: ts,
                open: parseFloat(item[1]),
                high: parseFloat(item[2]),
                low: parseFloat(item[3]),
                close: parseFloat(item[4]),
                volume: parseInt(item[5], 10) || 0,
              });
            }
          }
        }
      } catch {
        break;
      }

      currentFrom = currentTo + 1;
    }

    if (allCandles.length > 0) {
      allCandles.sort((a, b) => a.timestamp - b.timestamp);
      return allCandles;
    }
    return null;
  }
}
