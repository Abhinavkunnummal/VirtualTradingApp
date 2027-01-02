import { generateTOTP, AngelOneService } from '../src/modules/market-data/angelOne.service';
import { MarketDataService } from '../src/modules/market-data/marketData.service';
import { ChartStreamService } from '../src/modules/market-data/chartStream.service';
import { RealtimeMarketService } from '../src/modules/market-data/realtimeMarket.service';

describe('Angel One SmartAPI Provider & Real-Time Data Suite', () => {
  describe('TOTP Generation (RFC 6238)', () => {
    it('should generate a 6-digit numeric TOTP string from a base32 secret', () => {
      const secret = 'JBSWY3DPEHPK3PXP'; // Standard test secret (ASCII: "12345678901234567890")
      const totp = generateTOTP(secret);
      expect(totp).toMatch(/^\d{6}$/);
      expect(totp.length).toBe(6);
    });

    it('should handle spaces, dashes and case insensitivity in base32 secret', () => {
      const s1 = 'jbsw y3dp ehpk 3pxp';
      const s2 = 'JBSWY3DPEHPK3PXP';
      expect(generateTOTP(s1)).toBe(generateTOTP(s2));
    });

    it('should return empty string for missing or invalid secret', () => {
      expect(generateTOTP('')).toBe('');
    });
  });

  describe('Angel One Token Resolution', () => {
    it('should resolve symbol tokens for major Indian equities across NSE and BSE', () => {
      const relToken = AngelOneService.resolveToken('RELIANCE');
      expect(relToken).not.toBeNull();
      expect(relToken?.token).toBe('2885');
      expect(relToken?.exchange).toBe('NSE');
      expect(relToken?.exchType).toBe(1);

      const sbinToken = AngelOneService.resolveToken('SBIN');
      expect(sbinToken?.token).toBe('3045');

      const yesToken = AngelOneService.resolveToken('YESBANK');
      expect(yesToken?.token).toBe('11915');

      const ideaToken = AngelOneService.resolveToken('IDEA');
      expect(ideaToken?.token).toBe('14366');

      const jioToken = AngelOneService.resolveToken('JIOFIN');
      expect(jioToken?.token).toBe('18143');

      const knrToken = AngelOneService.resolveToken('KNRCON');
      expect(knrToken?.token).toBe('15283');
    });

    it('should resolve Indian index tokens correctly', () => {
      const nifty = AngelOneService.resolveToken('NIFTY 50');
      expect(nifty?.token).toBe('99926000');
      expect(nifty?.exchange).toBe('NSE');

      const bankNifty = AngelOneService.resolveToken('BANKNIFTY');
      expect(bankNifty?.token).toBe('99926009');

      const sensex = AngelOneService.resolveToken('SENSEX');
      expect(sensex?.token).toBe('99919000');
      expect(sensex?.exchange).toBe('BSE');
    });

    it('should never resolve an ETF or stock to an index token by substring', () => {
      expect(AngelOneService.resolveToken('NIFTYBEES')).toBeNull();
      expect(AngelOneService.resolveToken('NIFTY IT')).toBeNull();
    });

    it('should resolve MCX commodities to the nearest unexpired future', () => {
      const future = (token: string, expiry: string) => ({
        token, symbol: `GOLD${expiry}FUT`, name: 'GOLD', expiry, exch_seg: 'MCX', instrumenttype: 'FUTCOM',
      });
      const records = [future('3', '05APR2027'), future('1', '05DEC2026'), future('2', '05FEB2027')];
      AngelOneService.ingestScrips(records, Date.UTC(2026, 11, 26));

      expect(AngelOneService.resolveToken('GOLD')).toEqual({ token: '2', exchange: 'MCX', exchType: 5 });
      expect(AngelOneService.resolveToken('GOLD 1KG')?.token).toBe('2');
    });

    it('should prefer NSE for a dual-listed symbol and honour an explicit exchange', () => {
      AngelOneService.ingestScrips([
        { token: '532555', symbol: 'NTPC', name: 'NTPC', exch_seg: 'BSE', instrumenttype: '' },
        { token: '11630', symbol: 'NTPC-EQ', name: 'NTPC', exch_seg: 'NSE', instrumenttype: '' },
      ]);
      expect(AngelOneService.resolveToken('NTPC')?.token).toBe('11630');
      expect(AngelOneService.resolveToken('BSE:NTPC')?.token).toBe('532555');
    });
  });

  describe('SmartStream binary decoding', () => {
    it('should decode an ArrayBuffer quote frame and notify every symbol sharing the token', () => {
      const frame = Buffer.alloc(123);
      frame.writeUInt8(2, 0);
      frame.writeUInt8(1, 1);
      frame.write('2885', 2);
      frame.writeBigInt64LE(BigInt(1798106400000), 35);
      frame.writeBigInt64LE(122880n, 43);
      frame.writeBigInt64LE(9095754n, 67);
      frame.writeBigInt64LE(123000n, 91);
      frame.writeBigInt64LE(123560n, 99);
      frame.writeBigInt64LE(122300n, 107);
      frame.writeBigInt64LE(123500n, 115);

      const now = jest.spyOn(Date, 'now').mockReturnValue(Date.parse('2026-12-24T09:59:00Z'));
      const ticks: any[] = [];
      const listener = (t: any) => ticks.push(t);
      AngelOneService.addTickListener(listener);
      AngelOneService.subscribe('RELIANCE', 'room:decode');
      AngelOneService.handleMessage(frame.buffer.slice(frame.byteOffset, frame.byteOffset + 123));
      AngelOneService.removeTickListener(listener);
      AngelOneService.unsubscribe('RELIANCE', 'room:decode');

      expect(ticks).toEqual([{
        token: '2885', symbol: 'RELIANCE', exchange: 'NSE', price: 1228.8, volume: 9095754,
        timestamp: 1798106400, open: 1230, high: 1235.6, low: 1223, prevClose: 1235,
      }]);
      const quote = { price: 1228.8, change: -6.2 };
      now.mockReturnValue(Date.parse('2026-12-24T09:59:00Z'));
      expect(RealtimeMarketService.peekQuote('RELIANCE')).toMatchObject({ ...quote, status: 'LIVE' });
      now.mockReturnValue(Date.parse('2026-12-24T10:00:00Z')); // 15:30 IST
      expect(RealtimeMarketService.peekQuote('RELIANCE')).toMatchObject({ ...quote, status: 'CLOSED' });
      now.mockRestore();
    });
  });

  describe('Delayed Status Accuracy & Market Hours', () => {
    it('should accurately report delayed flag when broker/finnhub is not connected', () => {
      // Crypto on Binance is always LIVE (delayed = false)
      expect(ChartStreamService.isDelayed('BTC/USDT')).toBe(false);
      expect(ChartStreamService.isDelayed('ETH/USDT')).toBe(false);

      // Without Angel One connected, Indian stocks must be reported as delayed = true
      expect(ChartStreamService.isDelayed('RELIANCE')).toBe(!AngelOneService.isConnected());
      expect(ChartStreamService.isDelayed('SBIN')).toBe(!AngelOneService.isConnected());
      expect(ChartStreamService.isDelayed('YESBANK')).toBe(!AngelOneService.isConnected());
    });

    it('should provide complete exchange market session status without throwing', () => {
      const status = MarketDataService.getMarketStatus();
      expect(status).toBeDefined();
      expect(Array.isArray(status.exchanges)).toBe(true);

      const nse = status.exchanges.find((e) => e.exchange === 'NSE');
      expect(nse).toBeDefined();
      expect(['PRE_OPEN', 'REGULAR', 'POST_CLOSE', 'CLOSED']).toContain(nse?.session);
      expect(typeof nse?.isOpen).toBe('boolean');

      const crypto = status.exchanges.find((e) => e.exchange === 'CRYPTO');
      expect(crypto?.isOpen).toBe(true);
      expect(crypto?.session).toBe('24_7');

      const mcx = status.exchanges.find((e) => e.exchange === 'MCX');
      expect(mcx).toBeDefined();
      expect(['REGULAR', 'CLOSED']).toContain(mcx?.session);
    });
  });

  describe('Viewer-Based Subscription & Cap Guards', () => {
    it('should enforce subscription cap of 500 tokens', () => {
      expect(AngelOneService.SUBSCRIPTION_CAP).toBe(500);
    });

    it('should cleanly handle subscribe and unsubscribe without throwing', () => {
      expect(() => {
        AngelOneService.subscribe('RELIANCE', 'room:test:1');
        AngelOneService.subscribe('RELIANCE', 'room:test:2');
        AngelOneService.unsubscribe('RELIANCE', 'room:test:1');
        AngelOneService.unsubscribe('RELIANCE', 'room:test:2');
      }).not.toThrow();
    });
  });
});
