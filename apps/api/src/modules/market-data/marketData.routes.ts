import express, { Request, Response } from 'express';
import { z } from 'zod';
import { MarketDataService, CandleInterval, HistoryRange, Candle } from './marketData.service';
import { AlphaVantageService } from './alphaVantage.service';
import { TechnicalIndicatorService, TechnicalIndicators } from './indicators';
import { RealtimeMarketService } from './realtimeMarket.service';
import { InstrumentMasterService, InstrumentSearchQuerySchema } from './instrumentMaster.service';
import { roundPrice, withDeadline } from './quoteProviders';
import { optionalAuth } from '../../middleware/auth.middleware';

export const marketDataRouter = express.Router();

marketDataRouter.use(optionalAuth);

/** Longest the app's price refresh waits for a slow provider before settling for the last price. */
const QUOTES_WAIT_MS = 2000;

/**
 * Replaces catalog placeholder prices with live quotes. Waits about a second when most prices are
 * unknown, and not at all otherwise: the refresh carries on and the ticker streams the changes.
 */
const withLivePrices = async (instruments: any[]) => {
  if (process.env.NODE_ENV === 'test' || instruments.length === 0) return instruments;
  const symbols = instruments.slice(0, 300).map((i) => i.symbol as string);
  // Warms the quote cache; rows still missing after the deadline are filled by the ticker stream
  const known = symbols.filter((s) => RealtimeMarketService.peekQuote(s)).length;
  const refresh = RealtimeMarketService.getLiveQuotes(symbols, 60 * 1000);
  if (known < symbols.length / 2) await withDeadline(refresh, 1200, undefined);
  return instruments.map((item) => {
    const quote = RealtimeMarketService.peekQuote(item.symbol);
    // A currency mismatch means the ticker resolved to a different exchange's listing
    if (!quote || quote.currency !== item.currency) return item;
    return {
      ...item,
      price: quote.price,
      change: quote.change,
      changePercent: quote.changePercent,
      isPositive: quote.change >= 0,
      isSimulated: false,
      status: quote.status,
    };
  });
};

const handleInstrumentSearch = async (req: Request, res: Response) => {
  const query = (((req.query.q || req.query.query || req.query.keywords) as string) || '').trim();
  const exchange = ((req.query.exchange as string) || 'ALL').trim().toUpperCase();
  const categoryOrType = (((req.query.type || req.query.category) as string) || 'ALL').trim();
  const page = Math.max(1, parseInt((req.query.page || req.query.cursor) as string, 10) || 1);
  const limit = Math.min(1000, Math.max(1, parseInt(req.query.limit as string, 10) || 50));

  const searchResult = await InstrumentMasterService.searchInstruments({
    query,
    exchange,
    category: categoryOrType,
    page,
    limit,
  });

  return res.status(200).json({
    success: true,
    total: searchResult.total,
    count: searchResult.instruments.length,
    page: searchResult.page,
    limit: searchResult.limit,
    totalPages: searchResult.totalPages,
    instruments: await withLivePrices(searchResult.instruments),
  });
};

marketDataRouter.get('/instruments/search', handleInstrumentSearch);
marketDataRouter.get('/search', handleInstrumentSearch);

const handleInstrumentSync = async (_req: Request, res: Response) => {
  try {
    const result = await InstrumentMasterService.syncFromUpstream();
    return res.status(200).json({
      success: true,
      message: 'Instrument master synchronized successfully.',
      ...result,
    });
  } catch (err: any) {
    return res.status(500).json({
      success: false,
      message: err.message || 'Failed to synchronize instruments.',
    });
  }
};

marketDataRouter.post('/instruments/sync', handleInstrumentSync);
marketDataRouter.post('/sync', handleInstrumentSync);

const handleInstrumentList = async (req: Request, res: Response) => {
  const exchange = ((req.query.exchange as string) || 'ALL').trim().toUpperCase();
  const category = (((req.query.category || req.query.type) as string) || 'ALL').trim().toUpperCase();
  const query = (((req.query.query || req.query.q) as string) || '').trim();

  const searchResult = await InstrumentMasterService.searchInstruments({
    query,
    exchange,
    category,
    page: 1,
    limit: Math.min(1000, Math.max(1, parseInt(req.query.limit as string, 10) || 500)),
  });

  return res.status(200).json({
    success: true,
    total: searchResult.total,
    count: searchResult.instruments.length,
    instruments: await withLivePrices(searchResult.instruments),
  });
};

marketDataRouter.get('/instruments', handleInstrumentList);

// GET /api/v1/market/instruments/:id
marketDataRouter.get('/instruments/:id', (req: Request, res: Response) => {
  const symbol = req.params.id as string;
  const meta = MarketDataService.getInstrument(symbol);
  if (meta) {
    return res.status(200).json({
      success: true,
      instrument: meta,
    });
  }

  return res.status(404).json({
    success: false,
    message: `Instrument "${symbol}" not found in market master.`,
  });
});

// Handler for single quote resolution
const handleQuoteRequest = async (symbol: string, res: Response, sourceParam?: string) => {
  const isTest = process.env.NODE_ENV === 'test';
  const forceLive = sourceParam === 'live';
  const forceSimulated = sourceParam === 'simulated';

  // 1. Try real-time live market feed (Finnhub / Twelve Data / Yahoo Finance) when not running synthetic unit tests
  if (!forceSimulated && (!isTest || forceLive)) {
    try {
      const liveQuote = await RealtimeMarketService.getLiveQuote(symbol);
      if (liveQuote) {
        return res.status(200).json({
          success: true,
          quote: liveQuote,
        });
      }
    } catch {
      // Non-fatal, fallback to local simulator
    }
  }

  const quote = MarketDataService.getQuote(symbol);
  if (quote) {
    return res.status(200).json({
      success: true,
      quote,
    });
  }

  // If not in local instrument master, check Alpha Vantage
  const isCrypto = symbol.includes('/') || ['BTC', 'ETH', 'SOL', 'USDT'].includes(symbol.toUpperCase());
  const avQuote = isCrypto
    ? await AlphaVantageService.fetchCryptoRate(symbol.split('/')[0], symbol.split('/')[1] || 'USD')
    : await AlphaVantageService.fetchGlobalQuote(symbol);

  if (avQuote) {
    return res.status(200).json({
      success: true,
      quote: avQuote,
    });
  }

  return res.status(404).json({
    success: false,
    message: `Instrument "${symbol}" not found in supported market master or live feed.`,
  });
};

// GET /api/v1/market-data/quote/:symbol
marketDataRouter.get(['/quote/:symbol(*)', '/quote/:symbol'], async (req: Request, res: Response) => {
  const symbol = ((req.query.symbol as string) || req.params.symbol) as string;
  const source = (req.query.source || (req.query.live === 'true' ? 'live' : '')) as string;
  return handleQuoteRequest(symbol, res, source);
});

// GET /api/v1/market/quotes/:id
marketDataRouter.get(['/quotes/:id(*)', '/quotes/:id'], async (req: Request, res: Response) => {
  const symbol = ((req.query.symbol as string) || req.params.id) as string;
  const source = (req.query.source || (req.query.live === 'true' ? 'live' : '')) as string;
  return handleQuoteRequest(symbol, res, source);
});

// GET /api/v1/market-data/quotes
marketDataRouter.get('/quotes', async (req: Request, res: Response) => {
  let rawSymbols = (req.query.symbols as string) || '';
  if (!rawSymbols) {
    // Default to all known instruments when symbols param is omitted
    rawSymbols = MarketDataService.getAllInstruments().map((i) => i.symbol).join(',');
  }

  const isTest = process.env.NODE_ENV === 'test';
  const forceLive = req.query.source === 'live' || req.query.live === 'true';
  const forceSimulated = req.query.source === 'simulated';

  const symbols = rawSymbols.split(',').map((s) => s.trim()).filter(Boolean);
  const quotes = await Promise.all(
    symbols.map(async (sym) => {
      if (!forceSimulated && (!isTest || forceLive)) {
        try {
          const live = await RealtimeMarketService.getDisplayQuote(sym, QUOTES_WAIT_MS);
          if (live) return live;
          if (live === undefined) return null; // still loading: leave it out rather than invent a price
        } catch {
          // Fallback
        }
      }
      return MarketDataService.getQuote(sym);
    })
  );

  const validQuotes = quotes.filter(Boolean);

  return res.status(200).json({
    success: true,
    count: validQuotes.length,
    quotes: validQuotes,
  });
});

// Handler for candles request (supporting both query param GET /candles?symbol=... and route param GET /candles/:symbol)
const handleCandlesRequest = async (req: Request, res: Response) => {
  const paramVal = req.params.symbol || req.params.id;
  const rawParam = Array.isArray(paramVal) ? paramVal[0] : paramVal;
  const rawQuery = Array.isArray(req.query.symbol) ? req.query.symbol[0] : req.query.symbol;
  const rawSymbol = String(rawQuery || rawParam || '').trim();
  if (!rawSymbol) {
    return res.status(400).json({
      success: false,
      message: 'Parameter "symbol" is required.',
    });
  }

  const canonicalSymbol = RealtimeMarketService.canonicalizeSymbol(rawSymbol);

  const rawInterval = String(req.query.interval || '15m').trim();
  const normalizedInterval = rawInterval === '1M' ? '1mo' : rawInterval;

  const candlesQuerySchema = z.object({
    symbol: z.string().min(1, 'Symbol is required').trim().toUpperCase(),
    interval: z.enum(['1m', '5m', '15m', '30m', '1h', '1d', '1w', '1mo', '1M']).default('15m'),
    limit: z.coerce.number().int().min(1).max(5000).optional(),
  });

  const queryValidation = candlesQuerySchema.safeParse({
    symbol: canonicalSymbol,
    interval: normalizedInterval,
    limit: req.query.limit,
  });

  if (!queryValidation.success) {
    return res.status(400).json({
      success: false,
      message: 'Invalid candle query parameters.',
      errors: queryValidation.error.format(),
    });
  }

  const { symbol, interval } = queryValidation.data;
  const rawRange = req.query.range as HistoryRange | undefined;
  const rawLimit = queryValidation.data.limit;
  const range = rawRange || (rawLimit ? undefined : '1D');
  const limit = rawLimit;
  const from = req.query.from ? parseInt(req.query.from as string, 10) : undefined;
  const to = req.query.to ? parseInt(req.query.to as string, 10) : undefined;
  const includeIndicators = req.query.indicators === 'true';

  const isTest = process.env.NODE_ENV === 'test';
  const forceLive = req.query.source === 'live' || req.query.live === 'true';
  const forceSimulated = req.query.source === 'simulated';

  const formatCandles = (candles: Candle[]) => {
    const formatted = candles.map((c) => ({
      time: c.timestamp,
      timestamp: c.timestamp,
      open: roundPrice(c.open),
      high: roundPrice(c.high),
      low: roundPrice(c.low),
      close: roundPrice(c.close),
      volume: Number(c.volume.toFixed(2)),
    }));
    formatted.sort((a, b) => a.time - b.time);
    return formatted;
  };

  // Resolve instrument metadata from Master Catalog
  const masterInst = await InstrumentMasterService.getInstrumentAsync(symbol);

  // 1. Mutual Funds (AMFI): Continuous daily NAV line series (NAV is published once daily after market close)
  // Outside tests the real NAV history is served by step 3
  if (
    (masterInst?.assetClass === 'MUTUAL_FUND' || masterInst?.exchange === 'AMFI') &&
    (forceSimulated || (isTest && !forceLive))
  ) {
    const navPrice = masterInst.nav || masterInst.basePrice || 100.0;
    const count = Math.min(limit || 60, 365);
    const nowSec = Math.floor(Date.now() / 1000);
    const daySec = 86400;
    const mfCandles: Candle[] = [];
    let currentNav = navPrice;

    for (let i = count - 1; i >= 0; i--) {
      const ts = nowSec - i * daySec;
      const date = new Date(ts * 1000);
      if (date.getUTCDay() === 0 || date.getUTCDay() === 6) continue;

      const seed = Math.sin(ts + masterInst.symbol.charCodeAt(0)) * 0.003;
      const dayNav = parseFloat((currentNav * (1 + seed)).toFixed(2));
      mfCandles.push({
        timestamp: ts,
        open: dayNav,
        high: dayNav,
        low: dayNav,
        close: dayNav,
        volume: 1000,
      });
      currentNav = dayNav;
    }

    const sortedCandles = formatCandles(mfCandles);
    return res.status(200).json({
      success: true,
      symbol: masterInst.symbol,
      name: masterInst.displayName,
      exchange: 'AMFI',
      category: 'MUTUAL_FUND',
      currency: 'INR',
      interval: '1d',
      requestedRange: range || '1M',
      actualRange: sortedCandles.length > 0
        ? `${new Date(sortedCandles[0].time * 1000).toISOString().split('T')[0]} to ${new Date(sortedCandles[sortedCandles.length - 1].time * 1000).toISOString().split('T')[0]}`
        : 'Current NAV',
      count: sortedCandles.length,
      from: sortedCandles.length > 0 ? sortedCandles[0].time : nowSec,
      to: sortedCandles.length > 0 ? sortedCandles[sortedCandles.length - 1].time : nowSec,
      status: 'DAILY_NAV',
      provider: 'AMFI NAV Master (Daily Closing NAV)',
      rangeNotice: 'Mutual Fund NAV is updated once daily on market business days after 9:00 PM IST.',
      candles: sortedCandles,
    });
  }

  // 3. Try real-time live candles (Binance / Angel One / Finnhub / Twelve Data / Yahoo Finance) when not in synthetic unit tests
  if (!forceSimulated && (!isTest || forceLive)) {
    try {
      const liveResult = await RealtimeMarketService.getLiveCandles(
        symbol,
        interval as CandleInterval,
        range,
        limit,
        includeIndicators,
        from,
        to
      );
      if (liveResult && liveResult.candles && liveResult.candles.length > 0) {
        let finalCandles = liveResult.candles;
        if ((interval === '1w' || interval === '1mo' || interval === '1M') && liveResult.interval === '1d') {
          finalCandles = RealtimeMarketService.aggregateCandles(liveResult.candles, interval === '1M' ? '1mo' : (interval as any));
        }

        const sortedCandles = formatCandles(finalCandles);
        let rangeNotice: string | undefined = liveResult.rangeNotice;
        if (liveResult.status === 'SIMULATED') {
          rangeNotice = `Live provider feed currently unavailable for ${symbol}. Showing simulated candles.`;
        } else if (masterInst?.exchange === 'AMFI') {
          rangeNotice = 'Mutual Fund NAV is updated once daily on market business days after 9:00 PM IST.';
        }

        if (!rangeNotice && range && ['1Y', '3Y', '5Y', 'MAX', 'ALL'].includes(range) && sortedCandles.length > 0) {
          const spanDays = (sortedCandles[sortedCandles.length - 1].time - sortedCandles[0].time) / 86400;
          if (spanDays < 300) {
            rangeNotice = `${interval.toUpperCase()} candles have an intraday provider retention limit. Displaying longest available data window. Switch to 1D, 1W, or 1M for full multi-year history.`;
          }
        }

        return res.status(200).json({
          success: true,
          ...liveResult,
          interval,
          candles: sortedCandles,
          latestQuote: liveResult.latestQuote,
          rangeNotice,
        });
      }
    } catch {
      // Non-fatal, fall through to local fallback
    }
  }

  // No provider has data: say so. Invented candles would look like a real market.
  if (process.env.NODE_ENV !== 'test' && req.query.source !== 'simulated') {
    return res.status(503).json({
      success: false,
      symbol: symbol.toUpperCase(),
      interval,
      message: 'Live candles are unavailable for this symbol right now.',
    });
  }

  // 4. If in local instrument master or master catalog, return comprehensive historical data
  const meta = MarketDataService.getInstrument(symbol) || (masterInst ? {
    symbol: masterInst.symbol,
    name: masterInst.displayName,
    exchange: masterInst.exchange as any,
    category: (masterInst.assetClass === 'ETF' ? 'EQUITY' : masterInst.assetClass) as any,
    basePrice: masterInst.basePrice || 100.0,
    currency: masterInst.quoteCurrency || 'INR',
    lotSize: masterInst.lotSize || 1,
    tickSize: masterInst.tickSize || 0.05,
    volatility: 0.015,
  } : undefined);

  if (meta) {
    const result = MarketDataService.getHistoricalData(symbol, interval as CandleInterval, {
      limit,
      range,
      from,
      to,
      includeIndicators,
    });
    if (result) {
      let finalCandles = result.candles;
      if ((interval === '1w' || interval === '1mo' || interval === '1M') && result.interval === '1d') {
        finalCandles = RealtimeMarketService.aggregateCandles(result.candles, interval === '1M' ? '1mo' : (interval as any));
      }
      const sortedCandles = formatCandles(finalCandles);
      return res.status(200).json({
        success: true,
        ...result,
        interval,
        candles: sortedCandles,
        latestQuote: result.latestQuote,
        rangeNotice: result.retentionNotice || (!isTest ? `Live provider feed currently unavailable for ${symbol}. Showing continuous simulated market feed.` : undefined),
        retentionNotice: result.retentionNotice,
      });
    }
  }

  // 5. If Alpha Vantage requested, check Alpha Vantage based on interval
  if (AlphaVantageService.isConfigured()) {
    let liveCandles: Candle[] | null = null;
    let avStatus: 'LIVE' | 'HISTORICAL' = 'LIVE';

    if (interval === '1w') {
      liveCandles = await AlphaVantageService.fetchWeeklyCandles(symbol, limit || 260);
      avStatus = 'HISTORICAL';
    } else if (interval === '1mo' || interval === '1M') {
      liveCandles = await AlphaVantageService.fetchMonthlyCandles(symbol, limit || 60);
      avStatus = 'HISTORICAL';
    } else if (interval === '1d') {
      const outputsize =
        range === '5Y' || range === '3Y' || range === '1Y' || range === 'MAX' || range === 'ALL' || (limit && limit > 100)
          ? 'full'
          : 'compact';
      liveCandles = await AlphaVantageService.fetchDailyCandles(symbol, limit || 1260, outputsize);
    } else {
      liveCandles = await AlphaVantageService.fetchIntradayCandles(symbol, interval as CandleInterval, limit || 100);
    }

    if (liveCandles && liveCandles.length > 0) {
      let indicators: TechnicalIndicators | undefined;
      if (includeIndicators) {
        indicators = TechnicalIndicatorService.calculateAll(liveCandles);
      }

      const sortedCandles = formatCandles(liveCandles);

      return res.status(200).json({
        success: true,
        symbol: symbol.toUpperCase(),
        exchange: 'GLOBAL',
        interval,
        currency: 'USD',
        status: avStatus,
        provider: 'Alpha Vantage Global Market Feed',
        actualRange: `${new Date(sortedCandles[0].time * 1000).toISOString().split('T')[0]} to ${new Date(sortedCandles[sortedCandles.length - 1].time * 1000).toISOString().split('T')[0]}`,
        count: sortedCandles.length,
        from: sortedCandles[0].time,
        to: sortedCandles[sortedCandles.length - 1].time,
        candles: sortedCandles,
        indicators,
      });
    }
  }

  // 6. Simulated candles, only on request (source=simulated) and in tests
  const fallbackResult = MarketDataService.getHistoricalData(symbol, interval as CandleInterval, {
    limit: limit || 100,
    range: range || '1D',
    from,
    to,
    includeIndicators,
  });

  if (fallbackResult) {
    const sortedCandles = formatCandles(fallbackResult.candles);
    return res.status(200).json({
      success: true,
      ...fallbackResult,
      interval,
      candles: sortedCandles,
      rangeNotice: 'Live feed unavailable for this symbol. Displaying continuous simulated candles.',
      retentionNotice: 'Displaying continuous simulated candles.',
    });
  }

  const syntheticCandles = MarketDataService.getCandles(symbol, interval as CandleInterval, limit || 60, range, from, to);
  const formattedSynth = formatCandles(syntheticCandles);
  return res.status(200).json({
    success: true,
    symbol: symbol.toUpperCase(),
    exchange: 'NSE',
    interval,
    currency: 'INR',
    status: 'SIMULATED',
    candles: formattedSynth.length > 0 ? formattedSynth : [{
      time: Math.floor(Date.now() / 1000),
      timestamp: Math.floor(Date.now() / 1000),
      open: 100.0,
      high: 101.0,
      low: 99.0,
      close: 100.5,
      volume: 1000,
    }],
    rangeNotice: 'Live feed unavailable for this symbol. Displaying continuous simulated candles.',
    retentionNotice: 'Displaying continuous simulated candles.',
  });
};

// GET /api/v1/market-data/candles & GET /api/market/candles
marketDataRouter.get(['/candles', '/candles/'], handleCandlesRequest);

// GET /api/v1/market-data/candles/:symbol & GET /api/market/candles/:symbol
marketDataRouter.get(['/candles/:symbol(*)', '/candles/:symbol'], handleCandlesRequest);

// GET /api/v1/market/candles/:id
marketDataRouter.get(['/candles/:id(*)', '/candles/:id'], handleCandlesRequest);

// GET /api/v1/market-data/status & GET /api/v1/market/status
marketDataRouter.get('/status', (req: Request, res: Response) => {
  const status = MarketDataService.getMarketStatus();
  return res.status(200).json({
    success: true,
    ...status,
  });
});

// GET /api/v1/market-data/alpha/status
marketDataRouter.get('/alpha/status', (_req: Request, res: Response) => {
  return res.status(200).json({
    success: true,
    configured: AlphaVantageService.isConfigured(),
    provider: 'Alpha Vantage',
    features: ['GLOBAL_QUOTE', 'CURRENCY_EXCHANGE_RATE', 'TIME_SERIES_DAILY', 'TIME_SERIES_WEEKLY', 'TIME_SERIES_MONTHLY', 'TIME_SERIES_INTRADAY', 'SYMBOL_SEARCH'],
  });
});

// GET /api/v1/market-data/alpha/search
marketDataRouter.get('/alpha/search', async (req: Request, res: Response) => {
  const query = (((req.query.keywords || req.query.query || req.query.q) as string) || '').trim();
  if (!query) {
    return res.status(400).json({
      success: false,
      message: 'Query parameter required (e.g. ?keywords=AAPL or ?query=IBM)',
    });
  }

  const results = await AlphaVantageService.searchSymbols(query);
  return res.status(200).json({
    success: true,
    count: results.length,
    provider: 'Alpha Vantage',
    results,
  });
});

// GET /api/v1/market-data/alpha/quote/:symbol
marketDataRouter.get('/alpha/quote/:symbol', async (req: Request, res: Response) => {
  const symbol = req.params.symbol as string;
  const isCrypto = symbol.includes('/') || ['BTC', 'ETH', 'SOL', 'USDT'].includes(symbol.toUpperCase());

  let liveQuote = null;
  if (isCrypto) {
    const parts = symbol.toUpperCase().split('/');
    const from = parts[0];
    const to = parts[1] || 'USD';
    liveQuote = await AlphaVantageService.fetchCryptoRate(from, to);
  } else {
    liveQuote = await AlphaVantageService.fetchGlobalQuote(symbol);
  }

  if (liveQuote) {
    return res.status(200).json({
      success: true,
      provider: 'Alpha Vantage',
      quote: liveQuote,
    });
  }

  // Graceful fallback to internal simulated quote if instrument exists in master
  const simulated = MarketDataService.getQuote(symbol);
  if (simulated) {
    return res.status(200).json({
      success: true,
      provider: 'Internal Simulator (Fallback)',
      quote: simulated,
    });
  }

  return res.status(404).json({
    success: false,
    message: `Quote for "${symbol}" could not be retrieved from Alpha Vantage or local master.`,
  });
});

// GET /api/v1/market-data/alpha/candles/:symbol
marketDataRouter.get(['/alpha/candles/:symbol(*)', '/alpha/candles/:symbol'], async (req: Request, res: Response) => {
  const symbol = ((req.query.symbol as string) || req.params.symbol) as string;
  const limit = Math.min(Math.max(parseInt((req.query.limit as string) || '60', 10), 5), 1260);

  const liveCandles = await AlphaVantageService.fetchDailyCandles(symbol, limit);
  if (liveCandles && liveCandles.length > 0) {
    return res.status(200).json({
      success: true,
      symbol: symbol.toUpperCase(),
      interval: '1d',
      provider: 'Alpha Vantage',
      status: 'LIVE',
      candles: liveCandles,
    });
  }

  // Fallback to internal candle generator if instrument exists in local master
  const meta = MarketDataService.getInstrument(symbol);
  if (meta) {
    const candles = MarketDataService.getCandles(symbol, '1d', limit);
    return res.status(200).json({
      success: true,
      symbol: meta.symbol,
      interval: '1d',
      provider: 'Internal Simulator (Fallback)',
      status: 'SIMULATED',
      candles,
    });
  }

  return res.status(404).json({
    success: false,
    message: `Candles for "${symbol}" not found on Alpha Vantage or local simulator.`,
  });
});
