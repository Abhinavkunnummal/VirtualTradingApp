import mongoose from 'mongoose';
import { config } from '../../config';
import {
  MarketQuote,
  Candle,
  CandleInterval,
  HistoryRange,
  HistoricalDataResult,
  ExchangeType,
  AssetCategory,
  MarketDataService,
} from './marketData.service';
import { TechnicalIndicatorService } from './indicators';
import { HistoricalCandle } from '../../models/HistoricalCandle';
import { InstrumentMasterService } from './instrumentMaster.service';
import { AngelOneService } from './angelOne.service';
import { clampToSession, isMarketClosed } from './marketSession';
import {
  binanceGet,
  getBinanceTicker,
  getFinnhubQuote,
  getMcxFactor,
  getNavHistory,
  getYahooChart,
  getYahooQuote,
  YAHOO_SETTLE_SECONDS,
  roundChange,
  roundPrice,
  withDeadline,
} from './quoteProviders';

interface CacheEntry<T> {
  data: T;
  expiresAt: number;
}

interface SymbolMeta {
  yf: string;
  twelve?: string;
  finnhub?: string;
  category: AssetCategory;
  exchange: ExchangeType;
  name: string;
}

export const SYMBOL_MAPPINGS: Record<string, SymbolMeta> = {
  // NSE Equities
  'RELIANCE': { yf: 'RELIANCE.NS', category: 'EQUITY', exchange: 'NSE', name: 'Reliance Industries Ltd.' },
  'TCS': { yf: 'TCS.NS', category: 'EQUITY', exchange: 'NSE', name: 'Tata Consultancy Services' },
  'HDFCBANK': { yf: 'HDFCBANK.NS', category: 'EQUITY', exchange: 'NSE', name: 'HDFC Bank Limited' },
  'INFY': { yf: 'INFY.NS', category: 'EQUITY', exchange: 'NSE', name: 'Infosys Limited' },
  'ICICIBANK': { yf: 'ICICIBANK.NS', category: 'EQUITY', exchange: 'NSE', name: 'ICICI Bank Ltd.' },
  'SBIN': { yf: 'SBIN.NS', category: 'EQUITY', exchange: 'NSE', name: 'State Bank of India' },
  'TATAMOTORS': { yf: 'TMPV.NS', category: 'EQUITY', exchange: 'NSE', name: 'Tata Motors Limited' },
  'BAJFINANCE': { yf: 'BAJFINANCE.NS', category: 'EQUITY', exchange: 'NSE', name: 'Bajaj Finance Limited' },
  'BHARTIARTL': { yf: 'BHARTIARTL.NS', category: 'EQUITY', exchange: 'NSE', name: 'Bharti Airtel Limited' },
  'ITC': { yf: 'ITC.NS', category: 'EQUITY', exchange: 'NSE', name: 'ITC Limited' },
  'LT': { yf: 'LT.NS', category: 'EQUITY', exchange: 'NSE', name: 'Larsen & Toubro Ltd.' },
  'HINDUNILVR': { yf: 'HINDUNILVR.NS', category: 'EQUITY', exchange: 'NSE', name: 'Hindustan Unilever Ltd.' },
  'KOTAKBANK': { yf: 'KOTAKBANK.NS', category: 'EQUITY', exchange: 'NSE', name: 'Kotak Mahindra Bank' },
  'MARUTI': { yf: 'MARUTI.NS', category: 'EQUITY', exchange: 'NSE', name: 'Maruti Suzuki India Ltd.' },
  'SUNPHARMA': { yf: 'SUNPHARMA.NS', category: 'EQUITY', exchange: 'NSE', name: 'Sun Pharmaceutical Industries' },
  'WIPRO': { yf: 'WIPRO.NS', category: 'EQUITY', exchange: 'NSE', name: 'Wipro Limited' },
  'TITAN': { yf: 'TITAN.NS', category: 'EQUITY', exchange: 'NSE', name: 'Titan Company Limited' },
  'TATASTEEL': { yf: 'TATASTEEL.NS', category: 'EQUITY', exchange: 'NSE', name: 'Tata Steel Limited' },
  'AXISBANK': { yf: 'AXISBANK.NS', category: 'EQUITY', exchange: 'NSE', name: 'Axis Bank Limited' },
  'ZOMATO': { yf: 'ETERNAL.NS', category: 'EQUITY', exchange: 'NSE', name: 'Zomato Limited' },
  'JIOFIN': { yf: 'JIOFIN.NS', category: 'EQUITY', exchange: 'NSE', name: 'Jio Financial Services' },
  'YESBANK': { yf: 'YESBANK.NS', category: 'EQUITY', exchange: 'NSE', name: 'Yes Bank Limited' },
  'IDEA': { yf: 'IDEA.NS', category: 'EQUITY', exchange: 'NSE', name: 'Vodafone Idea Limited (Vi)' },
  'KNRCON': { yf: 'KNRCON.NS', category: 'EQUITY', exchange: 'NSE', name: 'KNR Constructions Limited' },

  // Adani Group Equities
  'ADANIENT': { yf: 'ADANIENT.NS', category: 'EQUITY', exchange: 'NSE', name: 'Adani Enterprises Ltd.' },
  'ADANIPORTS': { yf: 'ADANIPORTS.NS', category: 'EQUITY', exchange: 'NSE', name: 'Adani Ports and SEZ Ltd.' },
  'ADANIGREEN': { yf: 'ADANIGREEN.NS', category: 'EQUITY', exchange: 'NSE', name: 'Adani Green Energy Ltd.' },
  'ATGL': { yf: 'ATGL.NS', category: 'EQUITY', exchange: 'NSE', name: 'Adani Total Gas Ltd.' },
  'ADANIPOWER': { yf: 'ADANIPOWER.NS', category: 'EQUITY', exchange: 'NSE', name: 'Adani Power Ltd.' },
  'AMBUJACEM': { yf: 'AMBUJACEM.NS', category: 'EQUITY', exchange: 'NSE', name: 'Ambuja Cements Ltd.' },

  // Indian Indices
  'NIFTY 50': { yf: '^NSEI', category: 'INDEX', exchange: 'NSE', name: 'Nifty 50 Index' },
  'BANKNIFTY': { yf: '^NSEBANK', category: 'INDEX', exchange: 'NSE', name: 'Nifty Bank Index' },
  'FINNIFTY': { yf: 'NIFTY_FIN_SERVICE.NS', category: 'INDEX', exchange: 'NSE', name: 'Nifty Financial Services' },
  'SENSEX': { yf: '^BSESN', category: 'INDEX', exchange: 'BSE', name: 'BSE Sensex Index' },

  'MIDCPNIFTY': { yf: 'NIFTY_MID_SELECT.NS', category: 'INDEX', exchange: 'NSE', name: 'Nifty Midcap Select Index' },
  'BANKEX': { yf: 'BSE-BANK.BO', category: 'INDEX', exchange: 'BSE', name: 'BSE Bankex Index' },
  'BSE': { yf: 'BSE.NS', category: 'EQUITY', exchange: 'NSE', name: 'BSE Limited' },
  'CDSL': { yf: 'CDSL.NS', category: 'EQUITY', exchange: 'NSE', name: 'Central Depository Services Ltd.' },

  // Indian ETFs
  'NIFTYBEES': { yf: 'NIFTYBEES.NS', category: 'ETF', exchange: 'NSE', name: 'Nippon India ETF Nifty 50 BeES' },
  'BANKBEES': { yf: 'BANKBEES.NS', category: 'ETF', exchange: 'NSE', name: 'Nippon India ETF Nifty Bank BeES' },
  'GOLDBEES': { yf: 'GOLDBEES.NS', category: 'ETF', exchange: 'NSE', name: 'Nippon India ETF Gold BeES' },
  'SILVERBEES': { yf: 'SILVERBEES.NS', category: 'ETF', exchange: 'NSE', name: 'Nippon India ETF Silver BeES' },
  'MON100': { yf: 'MON100.NS', category: 'ETF', exchange: 'NSE', name: 'Motilal Oswal Nasdaq 100 ETF' },

  // MCX Commodities & Current-Month Futures Contracts
  'GOLD': { yf: 'GC=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Gold Futures' },
  'GOLD 1KG': { yf: 'GC=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Gold Futures 1KG' },
  'GOLDFUT': { yf: 'GC=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Gold Current-Month Futures' },
  'SILVER': { yf: 'SI=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Silver Futures' },
  'SILVER 30KG': { yf: 'SI=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Silver Futures 30KG' },
  'SILVERFUT': { yf: 'SI=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Silver Current-Month Futures' },
  'CRUDEOIL': { yf: 'CL=F', category: 'COMMODITY', exchange: 'MCX', name: 'Crude Oil Futures 100 BBL' },
  'CRUDE': { yf: 'CL=F', category: 'COMMODITY', exchange: 'MCX', name: 'Crude Oil Futures 100 BBL' },
  'CRUDEOILFUT': { yf: 'CL=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Crude Oil Current-Month Futures' },
  'NATURALGAS': { yf: 'NG=F', category: 'COMMODITY', exchange: 'MCX', name: 'Natural Gas Futures' },
  'NATGASFUT': { yf: 'NG=F', category: 'COMMODITY', exchange: 'MCX', name: 'MCX Natural Gas Current-Month Futures' },

  // Indian IPOs (Current & Upcoming Listings)
  'SWIGGY': { yf: 'SWIGGY.NS', category: 'IPO', exchange: 'NSE', name: 'Swiggy Limited IPO' },
  'HYUNDAI': { yf: 'HYUNDAI.NS', category: 'IPO', exchange: 'NSE', name: 'Hyundai Motor India Ltd IPO' },
  'NTPCGREEN': { yf: 'NTPCGREEN.NS', category: 'IPO', exchange: 'NSE', name: 'NTPC Green Energy Ltd IPO' },

  // Indian Mutual Funds (AMFI Daily NAV Master)
  'AXIS_BLUECHIP': { yf: '120465.MF', category: 'MUTUAL_FUND', exchange: 'AMFI', name: 'Axis Bluechip Fund - Direct Plan' },
  'HDFC_TOP100': { yf: '102000.MF', category: 'MUTUAL_FUND', exchange: 'AMFI', name: 'HDFC Top 100 Fund - Growth Option' },
  'NIPPON_SMALLCAP': { yf: '113177.MF', category: 'MUTUAL_FUND', exchange: 'AMFI', name: 'Nippon India Small Cap Fund' },
  'SBI_CONTRA': { yf: '102414.MF', category: 'MUTUAL_FUND', exchange: 'AMFI', name: 'SBI Contra Fund - Regular Plan' },

  // Crypto 24/7
  'BTC/USDT': { yf: 'BTC-USD', twelve: 'BTC/USD', finnhub: 'BINANCE:BTCUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Bitcoin 24/7' },
  'BTC': { yf: 'BTC-USD', twelve: 'BTC/USD', finnhub: 'BINANCE:BTCUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Bitcoin 24/7' },
  'BTCUSDT': { yf: 'BTC-USD', twelve: 'BTC/USD', finnhub: 'BINANCE:BTCUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Bitcoin 24/7' },
  'BTCUSD': { yf: 'BTC-USD', twelve: 'BTC/USD', finnhub: 'BINANCE:BTCUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Bitcoin 24/7' },
  'BTC/USD': { yf: 'BTC-USD', twelve: 'BTC/USD', finnhub: 'BINANCE:BTCUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Bitcoin 24/7' },
  'ETH/USDT': { yf: 'ETH-USD', twelve: 'ETH/USD', finnhub: 'BINANCE:ETHUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ethereum 24/7' },
  'ETH': { yf: 'ETH-USD', twelve: 'ETH/USD', finnhub: 'BINANCE:ETHUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ethereum 24/7' },
  'ETHUSDT': { yf: 'ETH-USD', twelve: 'ETH/USD', finnhub: 'BINANCE:ETHUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ethereum 24/7' },
  'ETHUSD': { yf: 'ETH-USD', twelve: 'ETH/USD', finnhub: 'BINANCE:ETHUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ethereum 24/7' },
  'ETH/USD': { yf: 'ETH-USD', twelve: 'ETH/USD', finnhub: 'BINANCE:ETHUSDT', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ethereum 24/7' },
  'SOL/USDT': { yf: 'SOL-USD', twelve: 'SOL/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Solana 24/7' },
  'SOL': { yf: 'SOL-USD', twelve: 'SOL/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Solana 24/7' },
  'SOLUSDT': { yf: 'SOL-USD', twelve: 'SOL/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Solana 24/7' },
  'DOGE/USDT': { yf: 'DOGE-USD', twelve: 'DOGE/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Dogecoin 24/7' },
  'DOGE': { yf: 'DOGE-USD', twelve: 'DOGE/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Dogecoin 24/7' },
  'DOGEUSDT': { yf: 'DOGE-USD', twelve: 'DOGE/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Dogecoin 24/7' },
  'BNB/USDT': { yf: 'BNB-USD', twelve: 'BNB/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Binance Coin 24/7' },
  'BNB': { yf: 'BNB-USD', twelve: 'BNB/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Binance Coin 24/7' },
  'BNBUSDT': { yf: 'BNB-USD', twelve: 'BNB/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Binance Coin 24/7' },
  'XRP': { yf: 'XRP-USD', twelve: 'XRP/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ripple 24/7' },
  'XRP/USDT': { yf: 'XRP-USD', twelve: 'XRP/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ripple 24/7' },
  'XRPUSDT': { yf: 'XRP-USD', twelve: 'XRP/USD', category: 'CRYPTO', exchange: 'CRYPTO', name: 'Ripple 24/7' },

  // US Equities
  'AAPL': { yf: 'AAPL', twelve: 'AAPL', finnhub: 'AAPL', category: 'EQUITY', exchange: 'US', name: 'Apple Inc.' },
  'NVDA': { yf: 'NVDA', twelve: 'NVDA', finnhub: 'NVDA', category: 'EQUITY', exchange: 'US', name: 'NVIDIA Corporation' },
  'MSFT': { yf: 'MSFT', twelve: 'MSFT', finnhub: 'MSFT', category: 'EQUITY', exchange: 'US', name: 'Microsoft Corporation' },
  'TSLA': { yf: 'TSLA', twelve: 'TSLA', finnhub: 'TSLA', category: 'EQUITY', exchange: 'US', name: 'Tesla Inc.' },
  'GOOGL': { yf: 'GOOGL', twelve: 'GOOGL', finnhub: 'GOOGL', category: 'EQUITY', exchange: 'US', name: 'Alphabet Inc. Class A' },
  'AMZN': { yf: 'AMZN', twelve: 'AMZN', finnhub: 'AMZN', category: 'EQUITY', exchange: 'US', name: 'Amazon.com Inc.' },
  'META': { yf: 'META', twelve: 'META', finnhub: 'META', category: 'EQUITY', exchange: 'US', name: 'Meta Platforms Inc.' },
  'NFLX': { yf: 'NFLX', twelve: 'NFLX', finnhub: 'NFLX', category: 'EQUITY', exchange: 'US', name: 'Netflix Inc.' },
  'AMD': { yf: 'AMD', twelve: 'AMD', finnhub: 'AMD', category: 'EQUITY', exchange: 'US', name: 'Advanced Micro Devices' },
  'COIN': { yf: 'COIN', twelve: 'COIN', finnhub: 'COIN', category: 'EQUITY', exchange: 'US', name: 'Coinbase Global Inc.' },
  'SPY': { yf: 'SPY', twelve: 'SPY', finnhub: 'SPY', category: 'INDEX', exchange: 'US', name: 'SPDR S&P 500 ETF' },
};

/** A real-time trade print pushed by a streaming provider. */
export interface LiveTick {
  symbol: string;
  price: number;
  timestamp: number; // unix seconds
  open?: number;
  high?: number;
  low?: number;
  prevClose?: number;
  dayVolume?: number;
}

const INTERVAL_SECONDS: Record<string, number> = {
  '1m': 60, '5m': 300, '15m': 900, '30m': 1800, '1h': 3600, '4h': 14400,
  '1d': 86400, '1w': 604800, '1mo': 2592000, '1M': 2592000,
};

const CRYPTO_PAIR = /^[A-Z0-9]+[-_]?(USDT|BUSD)$|^(BTC|ETH|SOL|DOGE|BNB|XRP)[-_]?USD$/;

export class RealtimeMarketService {
  /** Newest trade (unix seconds) seen on each exchange, which tells a holiday from a trading day. */
  private static lastExchangeTrade = new Map<string, number>();
  private static quoteCache = new Map<string, CacheEntry<MarketQuote> & { fetchedAt: number }>();
  private static candleCache = new Map<string, CacheEntry<HistoricalDataResult>>();
  private static inflightQuotes = new Map<string, Promise<MarketQuote | null>>();
  private static inflightCandles = new Map<string, Promise<HistoricalDataResult | null>>();
  /** Symbols whose providers all failed recently, to avoid hammering upstream. */
  private static retryAfter = new Map<string, number>();

  private static readonly TTL_CRYPTO = 800; // below the 1s broadcast cycle
  private static readonly TTL_ANGEL = 2000;
  private static readonly TTL_YAHOO = 5000;
  private static readonly TTL_FINNHUB = 10 * 1000; // free tier allows 60 calls a minute
  private static readonly TTL_NAV = 10 * 60 * 1000;
  private static readonly RETRY_DELAY = 15 * 1000;
  private static readonly QUOTE_DEADLINE = 15 * 1000; // long enough for a dead first source plus the fallback
  private static readonly CANDLE_SOURCE_DEADLINE = 12 * 1000;
  private static readonly CANDLE_QUOTE_WAIT = 400;
  private static readonly TTL_CANDLES_INTRADAY = 15 * 1000; // 15 seconds
  private static readonly TTL_CANDLES_DAILY = 5 * 60 * 1000; // 5 minutes

  /**
   * Canonicalize any ticker format (e.g., BTCUSDT, BTC/USDT, btc-usdt, btc_usdt, BTC)
   * through SYMBOL_MAPPINGS into its canonical instrument symbol representation.
   */
  public static canonicalizeSymbol(rawSymbol: string): string {
    if (!rawSymbol || typeof rawSymbol !== 'string') return '';
    const upper = rawSymbol.trim().toUpperCase();

    // 1. Direct match in SYMBOL_MAPPINGS
    const directMeta = SYMBOL_MAPPINGS[upper];

    // Match whole pairs only: substring checks would turn stocks such as SOLARINDS into coins
    const isCrypto = directMeta
      ? directMeta.category === 'CRYPTO'
      : upper.includes('/') || CRYPTO_PAIR.test(upper);

    if (isCrypto) {
      // Normalize to standard pair format: {COIN}/USDT
      let clean = upper.replace(/[\/\-_]/g, '');
      clean = clean.replace(/USDT$|USD$|BUSD$/, '');
      if (!clean) clean = 'BTC';
      return `${clean}/USDT`;
    }

    // 2. Indian equities with exchange suffixes (e.g. RELIANCE.NS -> RELIANCE)
    if (upper.endsWith('.NS') || upper.endsWith('.BO')) {
      const stripped = upper.replace(/\.(NS|BO)$/, '');
      if (SYMBOL_MAPPINGS[stripped]) return stripped;
    }

    // 3. Indian Index mappings
    if (upper === '^NSEI' || upper === 'NIFTY50' || upper === 'NIFTY 50') return 'NIFTY 50';
    if (upper === '^NSEBANK' || upper === 'BANKNIFTY' || upper === 'BANK NIFTY') return 'BANKNIFTY';
    if (upper === '^BSESN' || upper === 'SENSEX') return 'SENSEX';
    if (upper === 'FINNIFTY' || upper === 'FIN NIFTY') return 'FINNIFTY';

    // 4. Commodities
    if (upper === 'GC=F') return 'GOLD 1KG';
    if (upper === 'SI=F') return 'SILVER 30KG';
    if (upper === 'CL=F' || upper === 'CRUDE') return 'CRUDEOIL';
    if (upper === 'NG=F' || upper === 'NATURAL GAS') return 'NATURALGAS';

    // 5. If matches any existing mapping key directly
    if (SYMBOL_MAPPINGS[upper]) return upper;

    return upper;
  }

  /**
   * Resolve clean symbol mapping
   */
  public static getMapping(symbol: string): SymbolMeta {
    const upper = symbol.toUpperCase().trim();
    if (SYMBOL_MAPPINGS[upper]) return SYMBOL_MAPPINGS[upper];

    // Check instrument master
    const master = InstrumentMasterService.getInstrument(upper);
    if (master) {
      if (master.exchange === 'NSE') {
        return {
          yf: `${master.symbol}.NS`,
          category: master.assetClass as any,
          exchange: 'NSE',
          name: master.displayName,
        };
      } else if (master.exchange === 'BSE') {
        return {
          yf: `${master.symbol}.BO`,
          category: master.assetClass as any,
          exchange: 'BSE',
          name: master.displayName,
        };
      } else if (master.exchange === 'MCX') {
        const yfSym = master.symbol.includes('GOLD')
          ? 'GC=F'
          : master.symbol.includes('SILVER')
          ? 'SI=F'
          : master.symbol.includes('CRUDE')
          ? 'CL=F'
          : 'NG=F';
        return {
          yf: yfSym,
          category: 'COMMODITY',
          exchange: 'MCX',
          name: master.displayName,
        };
      } else if (master.exchange === 'AMFI') {
        return {
          yf: `${master.symbol}.MF`,
          category: 'MUTUAL_FUND',
          exchange: 'AMFI',
          name: master.displayName,
        };
      } else if (master.exchange === 'US') {
        return {
          yf: master.symbol,
          category: master.assetClass as any,
          exchange: 'US',
          name: master.displayName,
        };
      } else if (master.exchange === 'CRYPTO') {
        let bSym = master.symbol.replace('/', '').replace('-', '');
        if (!bSym.endsWith('USDT') && !bSym.endsWith('USD')) bSym = `${bSym}USDT`;
        return {
          yf: `${master.symbol.split('/')[0]}-USD`,
          twelve: `${master.symbol.split('/')[0]}/USD`,
          finnhub: `BINANCE:${bSym}`,
          category: 'CRYPTO',
          exchange: 'CRYPTO',
          name: master.displayName,
        };
      }
    }

    // Generic fallback for any user searched ticker
    const isCrypto = upper.includes('/') || CRYPTO_PAIR.test(upper);
    const isIndian = upper.endsWith('.NS') || upper.endsWith('.BO');
    if (isCrypto) {
      let bSym = upper.replace('/', '').replace('-', '');
      if (!bSym.endsWith('USDT') && !bSym.endsWith('USD') && !bSym.endsWith('BUSD')) {
        bSym = `${bSym}USDT`;
      }
      return {
        yf: `${upper.split('/')[0]}-USD`,
        twelve: `${upper.split('/')[0]}/USD`,
        finnhub: `BINANCE:${bSym}`,
        category: 'CRYPTO',
        exchange: 'CRYPTO',
        name: `${upper} 24/7`,
      };
    }
    return {
      yf: isIndian ? upper : upper.replace('/', '-'),
      category: 'EQUITY',
      exchange: isIndian ? 'NSE' : 'US',
      name: symbol,
    };
  }

  /**
   * Latest quote from the best available source: Binance (crypto), Angel One (India),
   * Finnhub (US), AMFI (funds), then Yahoo Finance. If every source fails, the last real
   * price is returned as DELAYED (CLOSED out of hours); simulated data is used only when no real price was ever seen.
   */
  public static async getLiveQuote(symbol: string, maxAgeMs = 0): Promise<MarketQuote | null> {
    const key = symbol.toUpperCase().trim();
    const cached = this.quoteCache.get(key);
    if (cached && (Date.now() < cached.expiresAt || Date.now() - cached.fetchedAt < maxAgeMs)) {
      return cached.data;
    }

    const inflight = this.inflightQuotes.get(key);
    if (inflight) return inflight;

    const request = withDeadline(this.refreshQuote(key), this.QUOTE_DEADLINE, undefined)
      .then((quote) => {
        if (quote !== undefined) return quote;
        this.retryAfter.set(key, Date.now() + this.RETRY_DELAY);
        return this.lastKnownQuote(key);
      })
      .finally(() => this.inflightQuotes.delete(key));
    this.inflightQuotes.set(key, request);
    return request;
  }

  /**
   * Quote for display: waits at most `waitMs` for a fresh price, then settles for the last real one
   * while the refresh carries on. Undefined means no real price is known yet. Orders must use
   * getLiveQuote instead.
   */
  public static async getDisplayQuote(symbol: string, waitMs: number): Promise<MarketQuote | null | undefined> {
    const key = symbol.toUpperCase().trim();
    const fresh = await withDeadline(this.getLiveQuote(key).catch(() => null), waitMs, undefined);
    if (fresh !== undefined) return fresh;
    const cached = this.quoteCache.get(key);
    if (!cached) return undefined;
    // Seconds-old prices keep their status so the badge does not flicker during a slow refresh
    return Date.now() - cached.fetchedAt < 30 * 1000 ? this.peekQuote(key) : this.lastKnownQuote(key);
  }

  /** Last real price when there is one, otherwise simulated data. */
  private static lastKnownQuote(key: string): MarketQuote | null {
    const lastReal = this.quoteCache.get(key)?.data;
    if (lastReal) return { ...lastReal, status: this.isClosed(lastReal) ? 'CLOSED' : 'DELAYED' };
    return MarketDataService.getQuote(key);
  }

  /** Quotes for many symbols at once; upstream calls are batched. */
  public static async getLiveQuotes(symbols: string[], maxAgeMs = 0): Promise<Map<string, MarketQuote>> {
    const unique = Array.from(new Set(symbols.map((s) => s.toUpperCase().trim()).filter(Boolean)));
    const quotes = await Promise.all(unique.map((s) => this.getLiveQuote(s, maxAgeMs).catch(() => null)));
    const result = new Map<string, MarketQuote>();
    quotes.forEach((q, i) => {
      if (q) result.set(unique[i], q);
    });
    return result;
  }

  /** Real market price for valuing a position, or null when only simulated data exists. */
  public static async getRealPrice(symbol: string): Promise<number | null> {
    const quote = await this.getLiveQuote(symbol).catch(() => null);
    return quote && quote.status !== 'SIMULATED' && quote.price > 0 ? quote.price : null;
  }

  /** Most recent real quote already in memory, without touching the network. */
  public static peekQuote(symbol: string): MarketQuote | undefined {
    const quote = this.quoteCache.get(symbol.toUpperCase().trim())?.data;
    // The market may have closed since this was cached
    return quote?.status === 'LIVE' && this.isClosed(quote) ? { ...quote, status: 'CLOSED' } : quote;
  }

  private static isClosed(quote: Pick<MarketQuote, 'exchange' | 'timestamp'>, secondsAgo = 0): boolean {
    return isMarketClosed(
      quote.exchange,
      Date.parse(quote.timestamp) / 1000,
      this.lastExchangeTrade.get(quote.exchange) || 0,
      Date.now() / 1000 - secondsAgo
    );
  }

  /** Applies a streamed trade to the cached quote so every consumer sees the same price. */
  public static applyTick(tick: LiveTick): MarketQuote | null {
    const key = tick.symbol.toUpperCase().trim();
    const base = this.quoteCache.get(key)?.data;
    const prevClose = tick.prevClose || (base ? base.price - base.change : 0);
    if (!(tick.price > 0) || !(prevClose > 0)) return null;
    const mapping = this.getMapping(key);
    const change = tick.price - prevClose;
    const price = roundPrice(tick.price);
    const quote = this.buildQuote(key, mapping, {
      price,
      change,
      changePercent: (change / prevClose) * 100,
      open: tick.open || base?.open || price,
      high: Math.max(tick.high || base?.high || price, price),
      low: Math.min(tick.low || base?.low || price, price),
      volume: tick.dayVolume || base?.volume || 0,
      currency: mapping.exchange === 'US' ? 'USD' : 'INR',
      status: 'LIVE',
      timestamp: tick.timestamp,
    });
    this.storeQuote(key, quote, 5000);
    return quote;
  }

  private static storeQuote(key: string, quote: MarketQuote, ttl: number): void {
    const now = Date.now();
    this.retryAfter.delete(key);
    this.quoteCache.set(key, { data: quote, expiresAt: now + ttl, fetchedAt: now });
  }

  private static buildQuote(
    key: string,
    mapping: SymbolMeta,
    q: {
      price: number; change: number; changePercent: number; open: number; high: number; low: number;
      volume: number; currency: string; status: MarketQuote['status']; timestamp: number;
      bid?: number; ask?: number; name?: string;
    }
  ): MarketQuote {
    const price = roundPrice(q.price);
    const lastTrade = this.lastExchangeTrade.get(mapping.exchange) || 0;
    this.lastExchangeTrade.set(mapping.exchange, Math.max(lastTrade, q.timestamp));
    const timestamp = new Date(q.timestamp * 1000).toISOString();
    const closed = q.status === 'LIVE' && this.isClosed({ exchange: mapping.exchange, timestamp });
    return {
      symbol: key,
      name: q.name || mapping.name,
      exchange: mapping.exchange,
      category: mapping.category,
      price,
      change: roundChange(q.change, price),
      changePercent: Number(q.changePercent.toFixed(2)),
      open: roundPrice(q.open),
      high: roundPrice(q.high),
      low: roundPrice(q.low),
      close: price,
      volume: Number(q.volume.toFixed(2)),
      bid: roundPrice(q.bid || price * 0.9998),
      ask: roundPrice(q.ask || price * 1.0002),
      currency: q.currency,
      status: closed ? 'CLOSED' : q.status,
      timestamp,
    };
  }

  private static async refreshQuote(key: string): Promise<MarketQuote | null> {
    if (Date.now() >= (this.retryAfter.get(key) || 0)) {
      await InstrumentMasterService.getInstrumentAsync(key).catch(() => undefined);
      const mapping = this.getMapping(key);

      for (const source of this.quoteSources(key, mapping)) {
        const result = await source().catch(() => null);
        if (result) {
          this.storeQuote(key, result.quote, result.ttl);
          return result.quote;
        }
      }
      this.retryAfter.set(key, Date.now() + this.RETRY_DELAY);
    }

    return this.lastKnownQuote(key);
  }

  /** Provider chain for an instrument, best source first. */
  private static quoteSources(
    key: string,
    mapping: SymbolMeta
  ): Array<() => Promise<{ quote: MarketQuote; ttl: number } | null>> {
    const nowSec = () => Math.floor(Date.now() / 1000);

    if (mapping.exchange === 'AMFI') {
      return [async () => {
        const history = await getNavHistory(this.schemeCode(mapping));
        const last = history[history.length - 1];
        if (!last) return null;
        const prev = history[history.length - 2]?.nav ?? last.nav;
        const change = last.nav - prev;
        return {
          ttl: this.TTL_NAV,
          quote: this.buildQuote(key, mapping, {
            price: last.nav, change, changePercent: (change / prev) * 100,
            open: last.nav, high: last.nav, low: last.nav, volume: 0,
            bid: last.nav, ask: last.nav, // funds transact at NAV, there is no spread
            currency: 'INR', status: 'DELAYED', timestamp: last.timestamp,
          }),
        };
      }];
    }

    const sources: Array<() => Promise<{ quote: MarketQuote; ttl: number } | null>> = [];

    if (mapping.category === 'CRYPTO') {
      sources.push(async () => {
        const t = await getBinanceTicker(this.toBinancePair(key));
        const price = Number(t?.lastPrice);
        if (!(price > 0)) return null;
        return {
          ttl: this.TTL_CRYPTO,
          quote: this.buildQuote(key, mapping, {
            price, change: Number(t.priceChange), changePercent: Number(t.priceChangePercent),
            open: Number(t.openPrice), high: Number(t.highPrice), low: Number(t.lowPrice),
            volume: Number(t.volume), bid: Number(t.bidPrice), ask: Number(t.askPrice),
            currency: 'USD', status: 'LIVE', timestamp: Math.floor(Number(t.closeTime) / 1000) || nowSec(),
          }),
        };
      });
    }

    if (this.isIndian(mapping) && AngelOneService.hasSession()) {
      sources.push(async () => {
        const q = await AngelOneService.getQuote(key);
        if (!q) return null;
        return {
          ttl: this.TTL_ANGEL,
          quote: this.buildQuote(key, mapping, { ...q, currency: 'INR', status: 'LIVE' }),
        };
      });
    }

    if (mapping.exchange === 'US' && config.finnhubApiKey) {
      sources.push(async () => {
        const q = await getFinnhubQuote(mapping.finnhub || mapping.yf);
        if (!q) return null;
        return {
          ttl: this.TTL_FINNHUB,
          quote: this.buildQuote(key, mapping, {
            price: q.c, change: q.d ?? 0, changePercent: q.dp ?? 0,
            open: q.o || q.c, high: q.h || q.c, low: q.l || q.c,
            volume: this.quoteCache.get(key)?.data.volume || 0, // not provided by this endpoint
            currency: 'USD', status: 'LIVE', timestamp: q.t || nowSec(),
          }),
        };
      });
    }

    sources.push(async () => {
      const q = await getYahooQuote(mapping.yf);
      if (!q) return null;
      // MCX contracts are priced off USD benchmarks and must be converted to INR units
      const factor = mapping.exchange === 'MCX' ? await getMcxFactor(mapping.yf) : 1;
      if (!factor) return null;
      // Yahoo counts pre-market as open although its price is still the last close. MCX is left to
      // Yahoo because the benchmark behind it keeps its own hours.
      const last = { exchange: mapping.exchange, timestamp: new Date(q.timestamp * 1000).toISOString() };
      const closed = q.marketClosed
        || (mapping.exchange !== 'MCX' && this.isClosed(last) && this.isClosed(last, YAHOO_SETTLE_SECONDS));
      return {
        ttl: this.TTL_YAHOO,
        quote: this.buildQuote(key, mapping, {
          ...q,
          price: q.price * factor, change: q.change * factor,
          open: q.open * factor, high: q.high * factor, low: q.low * factor,
          currency: mapping.exchange === 'MCX' ? 'INR' : q.currency,
          status: closed ? 'CLOSED' : 'DELAYED',
        }),
      };
    });

    return sources;
  }

  private static isIndian(mapping: SymbolMeta): boolean {
    return mapping.exchange === 'NSE' || mapping.exchange === 'BSE' || mapping.exchange === 'MCX';
  }

  private static schemeCode(mapping: SymbolMeta): string {
    return mapping.yf.match(/\d+/)?.[0] ?? '';
  }

  private static toBinancePair(key: string): string {
    const pair = key.replace(/[\/\-_]/g, '');
    if (/(USDT|BUSD)$/.test(pair)) return pair;
    return pair.endsWith('USD') ? `${pair}T` : `${pair}USDT`;
  }

  /**
   * Historical candles from Binance, Angel One, AMFI or Yahoo Finance. Falls back to candles
   * previously stored in MongoDB, and only then to simulated data.
   */
  public static async getLiveCandles(
    symbol: string,
    interval: CandleInterval = '15m',
    range?: HistoryRange,
    limit?: number,
    includeIndicators: boolean = true,
    from?: number,
    to?: number
  ): Promise<HistoricalDataResult | null> {
    const key = symbol.toUpperCase().trim();
    const cacheKey = `${key}:${interval}:${range || 'custom'}:${limit || 0}:${from || 0}:${to || 0}:${includeIndicators}`;
    const cached = this.candleCache.get(cacheKey);
    if (cached && Date.now() < cached.expiresAt) return cached.data;

    const inflight = this.inflightCandles.get(cacheKey);
    if (inflight) return inflight;
    const request = this.loadCandles(key, cacheKey, interval, range, limit, includeIndicators, from, to)
      .finally(() => this.inflightCandles.delete(cacheKey));
    this.inflightCandles.set(cacheKey, request);
    return request;
  }

  private static async loadCandles(
    key: string,
    cacheKey: string,
    interval: CandleInterval,
    range: HistoryRange | undefined,
    limit: number | undefined,
    includeIndicators: boolean,
    from: number | undefined,
    to: number | undefined
  ): Promise<HistoricalDataResult | null> {
    await InstrumentMasterService.getInstrumentAsync(key).catch(() => undefined);
    const mapping = this.getMapping(key);
    const seconds = INTERVAL_SECONDS[interval] || 900;
    const now = Math.floor(Date.now() / 1000);
    const end = to && to < now ? to : now;
    const isCurrent = end > now - seconds;
    const start = this.resolveStart(mapping, seconds, end, range, limit, from);

    const sources: Array<{ name: string; label: string; status: 'LIVE' | 'DELAYED'; load: () => Promise<Candle[]> }> = [];
    if (mapping.exchange === 'AMFI') {
      sources.push({
        name: 'AMFI', label: 'AMFI Daily NAV', status: 'DELAYED',
        load: async () => (await getNavHistory(this.schemeCode(mapping)))
          .map((p) => ({ timestamp: p.timestamp, open: p.nav, high: p.nav, low: p.nav, close: p.nav, volume: 0 })),
      });
    } else {
      if (mapping.category === 'CRYPTO') {
        sources.push({
          name: 'BINANCE', label: 'TradeVerse Real-Time Feed (Binance Spot Live)', status: 'LIVE',
          load: () => this.fetchBinanceCandles(key, interval, start, end),
        });
      }
      if (this.isIndian(mapping) && AngelOneService.hasSession()) {
        sources.push({
          name: 'ANGEL_ONE', label: 'TradeVerse Live Market Feed (Angel One SmartAPI)', status: 'LIVE',
          load: () => this.fetchAngelCandles(key, interval, start, end),
        });
      }
      sources.push({
        name: 'YAHOO',
        label: 'TradeVerse Market Feed (Yahoo Finance)',
        status: 'DELAYED',
        load: () => this.fetchYahooCandles(mapping, interval, seconds, start, end, isCurrent ? range : undefined),
      });
    }

    for (const source of sources) {
      let candles = await withDeadline(source.load().catch(() => [] as Candle[]), this.CANDLE_SOURCE_DEADLINE, []);
      // A 1D view means the latest session, which may be days ago over a weekend or holiday
      if (range === '1D' && seconds < 86400 && mapping.category !== 'CRYPTO') {
        candles = this.lastSession(candles);
      } else {
        candles = candles.filter((c) => c.timestamp >= start && c.timestamp <= end);
      }
      if (limit && !range) candles = candles.slice(-limit);
      if (candles.length === 0) continue;

      // The candles already end near the current price, so a slow quote must not hold the chart back
      const latestQuote = (isCurrent && await this.getDisplayQuote(key, this.CANDLE_QUOTE_WAIT)) || null;
      this.syncLastCandle(candles, latestQuote, seconds);
      if (source.name !== 'AMFI') {
        this.persistCandlesAsync(key, interval, candles, mapping.exchange, source.name).catch(() => {});
      }

      const currency = mapping.category === 'CRYPTO' || mapping.exchange === 'US' ? 'USD' : 'INR';
      const result = this.buildCandleResult(
        key, mapping, interval, range, candles, latestQuote, includeIndicators, currency, source.status, source.label
      );
      const ttl = seconds >= 86400 ? this.TTL_CANDLES_DAILY : this.TTL_CANDLES_INTRADAY;
      if (this.candleCache.size > 500) this.candleCache.clear();
      this.candleCache.set(cacheKey, { data: result, expiresAt: Date.now() + ttl });
      return result;
    }

    const stored = await this.getCachedCandles(key, interval, start, end, limit || 5000);
    if (stored) {
      const currency = mapping.category === 'CRYPTO' || mapping.exchange === 'US' ? 'USD' : 'INR';
      return this.buildCandleResult(
        key, mapping, interval, range, stored, null, includeIndicators, currency,
        'HISTORICAL', 'TradeVerse Historical Cache (MongoDB)'
      );
    }

    return MarketDataService.getHistoricalData(key, interval, { range, limit, from, to, includeIndicators });
  }

  private static buildCandleResult(
    key: string, mapping: SymbolMeta, interval: CandleInterval, range: HistoryRange | undefined,
    candles: Candle[], latestQuote: MarketQuote | null, includeIndicators: boolean, currency: string,
    status: HistoricalDataResult['status'], provider: string
  ): HistoricalDataResult {
    const day = (ts: number) => new Date(ts * 1000).toISOString().split('T')[0];
    const first = candles[0].timestamp;
    const last = candles[candles.length - 1].timestamp;
    return {
      symbol: key,
      name: mapping.name,
      exchange: mapping.exchange,
      category: mapping.category,
      currency,
      interval,
      requestedRange: range,
      actualRange: `${day(first)} to ${day(last)}`,
      from: first,
      to: last,
      count: candles.length,
      status,
      provider,
      candles,
      indicators: includeIndicators ? TechnicalIndicatorService.calculateAll(candles) : undefined,
      latestQuote: latestQuote || undefined,
    };
  }

  /** Start of the requested window in unix seconds. */
  private static resolveStart(
    mapping: SymbolMeta, seconds: number, end: number, range?: HistoryRange, limit?: number, from?: number
  ): number {
    if (from) return from;
    if (range) {
      // Always cover enough bars to draw a chart, e.g. daily candles on the 1D range
      const minimumBars = seconds >= 86400 ? 30 : 1;
      return Math.min(MarketDataService.getRangeBounds(range, end).from, end - minimumBars * seconds);
    }
    // Exchanges trade ~6h a day, 5 days a week, so look back further than limit * interval
    const sparse = mapping.category === 'CRYPTO' ? 1 : seconds < 86400 ? 6 : 1.6;
    const closedDays = mapping.category === 'CRYPTO' ? 0 : 5 * 86400;
    return end - Math.ceil((limit || 120) * seconds * sparse) - closedDays;
  }

  private static lastSession(candles: Candle[]): Candle[] {
    if (candles.length === 0) return candles;
    // Sessions are separated by hours of silence; walk back to the most recent gap
    let i = candles.length - 1;
    while (i > 0 && candles[i].timestamp - candles[i - 1].timestamp < 5 * 3600) i--;
    return candles.slice(i);
  }

  /** Folds the latest price into the forming bar, unless the quote belongs to a later bar. */
  private static syncLastCandle(candles: Candle[], quote: MarketQuote | null, seconds: number): void {
    if (!quote || quote.status === 'SIMULATED') return;
    const last = candles[candles.length - 1];
    const quoteTime = clampToSession(quote.exchange, Date.parse(quote.timestamp) / 1000);
    if (quoteTime < last.timestamp || quoteTime >= last.timestamp + seconds) return;
    last.close = quote.price;
    last.high = Math.max(last.high, quote.price);
    last.low = Math.min(last.low, quote.price);
  }

  private static async fetchBinanceCandles(
    key: string, interval: CandleInterval, start: number, end: number
  ): Promise<Candle[]> {
    const pair = this.toBinancePair(key);
    const binanceInterval = interval === '1mo' ? '1M' : interval;
    const candles: Candle[] = [];
    let endTime = end * 1000;

    // Page backwards so the newest candles are always present, up to 5000 bars
    while (candles.length < 5000) {
      const rows = await binanceGet(
        `/api/v3/klines?symbol=${encodeURIComponent(pair)}&interval=${binanceInterval}&limit=1000&endTime=${endTime}`
      );
      if (!Array.isArray(rows) || rows.length === 0) break;
      candles.unshift(...rows.map((k: any[]) => ({
        timestamp: Math.floor(Number(k[0]) / 1000),
        open: roundPrice(Number(k[1])),
        high: roundPrice(Number(k[2])),
        low: roundPrice(Number(k[3])),
        close: roundPrice(Number(k[4])),
        volume: Number(Number(k[5]).toFixed(2)),
      })));
      if (rows.length < 1000 || candles[0].timestamp <= start) break;
      endTime = Number(rows[0][0]) - 1;
    }
    return candles;
  }

  private static async fetchAngelCandles(
    key: string, interval: CandleInterval, start: number, end: number
  ): Promise<Candle[]> {
    const grouped = interval === '1w' || interval === '1mo' || interval === '1M';
    // Reach back past weekends and holidays so a 1D request still finds the last session
    const from = grouped || interval === '1d' ? start : Math.min(start, end - 5 * 86400);
    const candles = (await AngelOneService.fetchHistoricalCandles(key, grouped ? '1d' : interval, from, end)) || [];
    return grouped ? this.aggregateCandles(candles, interval as '1w' | '1mo' | '1M') : candles;
  }

  private static async fetchYahooCandles(
    mapping: SymbolMeta, interval: CandleInterval, seconds: number, start: number, end: number, range?: HistoryRange
  ): Promise<Candle[]> {
    const factor = mapping.exchange === 'MCX' ? await getMcxFactor(mapping.yf) : 1;
    if (!factor) return [];

    // Yahoo keeps limited intraday history and rejects requests that reach past it
    const now = Math.floor(Date.now() / 1000);
    const retentionDays = seconds < 300 ? 7 : seconds < 3600 ? 59 : seconds < 86400 ? 729 : Infinity;
    const from = Math.max(start, now - retentionDays * 86400, 0);
    if (from >= end) return [];
    const window = range === '1D' && seconds < 86400 ? { range: '1d' } : { from, to: end + 1 };

    const result = await getYahooChart(mapping.yf, this.toYahooInterval(interval), window);
    const quote = result?.indicators?.quote?.[0];
    if (!result?.timestamp || !quote) return [];

    const candles: Candle[] = [];
    result.timestamp.forEach((rawTime: number, i: number) => {
      const [open, high, low, close] = [quote.open?.[i], quote.high?.[i], quote.low?.[i], quote.close?.[i]];
      if (open == null || high == null || low == null || close == null) return;
      const bar: Candle = {
        timestamp: rawTime,
        open: roundPrice(open * factor),
        high: roundPrice(high * factor),
        low: roundPrice(low * factor),
        close: roundPrice(close * factor),
        volume: Math.round(quote.volume?.[i] ?? 0),
      };

      // Yahoo stamps the forming bar with the time of the last trade; fold it into its real bucket
      const prev = candles[candles.length - 1];
      if (prev && seconds < 86400) {
        const time = clampToSession(mapping.exchange, rawTime);
        bar.timestamp = prev.timestamp + Math.floor((time - prev.timestamp) / seconds) * seconds;
      }
      const isLast = i === result.timestamp.length - 1;
      const minGap = seconds < 86400 ? 1 : isLast ? seconds * 0.8 : 1;
      if (prev && bar.timestamp - prev.timestamp < minGap) {
        prev.high = Math.max(prev.high, bar.high);
        prev.low = Math.min(prev.low, bar.low);
        prev.close = bar.close;
        prev.volume = Math.max(prev.volume, bar.volume);
      } else {
        candles.push(bar);
      }
    });
    return candles;
  }

  private static toYahooInterval(interval: CandleInterval): string {
    switch (interval) {
      case '1h':
      case '4h': return '60m';
      case '1w': return '1wk';
      case '1mo':
      case '1M': return '1mo';
      default: return interval;
    }
  }

  /**
   * Aggregate daily candles into weekly ('1w') or monthly ('1mo' / '1M') candles
   */
  public static aggregateCandles(dailyCandles: Candle[], targetInterval: '1w' | '1mo' | '1M'): Candle[] {
    if (!dailyCandles || dailyCandles.length === 0) return [];
    if (targetInterval !== '1w' && targetInterval !== '1mo' && targetInterval !== '1M') return dailyCandles;

    const groups: Map<string, Candle[]> = new Map();

    for (const c of dailyCandles) {
      const date = new Date(c.timestamp * 1000);
      let groupKey: string;
      if (targetInterval === '1w') {
        const d = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()));
        const dayNum = d.getUTCDay() || 7;
        d.setUTCDate(d.getUTCDate() + 4 - dayNum);
        const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1));
        const weekNo = Math.ceil(((d.getTime() - yearStart.getTime()) / 86400000 + 1) / 7);
        groupKey = `${d.getUTCFullYear()}-W${weekNo}`;
      } else {
        groupKey = `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}`;
      }

      if (!groups.has(groupKey)) {
        groups.set(groupKey, []);
      }
      groups.get(groupKey)!.push(c);
    }

    const aggregated: Candle[] = [];
    for (const [, candleList] of groups) {
      if (candleList.length === 0) continue;
      candleList.sort((a, b) => a.timestamp - b.timestamp);
      const open = candleList[0].open;
      const close = candleList[candleList.length - 1].close;
      let high = -Infinity;
      let low = Infinity;
      let volume = 0;

      for (const c of candleList) {
        if (c.high > high) high = c.high;
        if (c.low < low) low = c.low;
        volume += c.volume;
      }

      aggregated.push({
        timestamp: candleList[0].timestamp,
        open: Number(open.toFixed(2)),
        high: Number(high.toFixed(2)),
        low: Number(low.toFixed(2)),
        close: Number(close.toFixed(2)),
        volume: Number(volume.toFixed(2)),
      });
    }

    aggregated.sort((a, b) => a.timestamp - b.timestamp);
    return aggregated;
  }

  /**
   * Query MongoDB cached candles for symbol, interval, and optional timestamp bounds
   */
  public static async getCachedCandles(
    symbol: string,
    interval: string,
    from?: number,
    to?: number,
    limit: number = 500
  ): Promise<Candle[] | null> {
    try {
      if (mongoose.connection.readyState !== 1) return null;
      const query: Record<string, any> = {
        symbol: symbol.toUpperCase(),
        interval,
        // Older rows were stored without a real source (and in USD for MCX), so ignore them
        source: { $in: ['BINANCE', 'ANGEL_ONE', 'YAHOO'] },
      };
      if (from || to) {
        query.timestamp = {};
        if (from) query.timestamp.$gte = from;
        if (to) query.timestamp.$lte = to;
      }
      const docs = await HistoricalCandle.find(query)
        .sort({ timestamp: -1 })
        .limit(limit)
        .lean();

      if (docs && docs.length > 0) {
        return docs.reverse().map((d: any) => ({
          timestamp: d.timestamp,
          open: d.open,
          high: d.high,
          low: d.low,
          close: d.close,
          volume: d.volume,
        }));
      }
    } catch {
      // Non-fatal
    }
    return null;
  }

  public static async persistCandlesAsync(
    symbol: string,
    interval: string,
    candles: Candle[],
    exchange: string = 'NSE',
    source: string = 'LIVE'
  ): Promise<void> {
    if (mongoose.connection.readyState !== 1) return;
    try {
      const ops = candles.map((c) => ({
        updateOne: {
          filter: { symbol: symbol.toUpperCase(), interval, timestamp: c.timestamp },
          update: {
            $set: {
              open: c.open,
              high: c.high,
              low: c.low,
              close: c.close,
              volume: c.volume,
              source,
              isSimulated: source === 'SIMULATOR',
            },
            $setOnInsert: {
              symbol: symbol.toUpperCase(),
              interval,
              exchange: exchange.toUpperCase(),
            },
          },
          upsert: true,
        },
      }));
      if (ops.length > 0) {
        await HistoricalCandle.bulkWrite(ops, { ordered: false });
      }
    } catch {
      // Non-fatal
    }
  }
}
