/**
 * Exchange session helpers. All timestamps are unix seconds.
 */

const DAY = 86400;
const IST_OFFSET = 19800;

const easternOffsetFormat = new Intl.DateTimeFormat('en-US', {
  timeZone: 'America/New_York',
  timeZoneName: 'shortOffset',
});

/** New York UTC offset in seconds, daylight saving included. */
export function usEasternOffset(ts: number): number {
  const zone = easternOffsetFormat
    .formatToParts(new Date(ts * 1000))
    .find((p) => p.type === 'timeZoneName')?.value;
  const hours = parseInt((zone || '').replace('GMT', ''), 10);
  return (Number.isFinite(hours) ? hours : -5) * 3600;
}

/** Regular cash-session bounds (seconds from local midnight) for exchanges that have one. */
function getSession(exchange: string, ts: number): { offset: number; open: number; close: number } | null {
  if (exchange === 'NSE' || exchange === 'BSE') {
    return { offset: IST_OFFSET, open: 33300, close: 55800 }; // 09:15 - 15:30 IST
  }
  if (exchange === 'US') {
    return { offset: usEasternOffset(ts), open: 34200, close: 57600 }; // 09:30 - 16:00 ET
  }
  return null;
}

/**
 * Exchanges publish closing-auction prints minutes after the bell. Pull those back into the
 * last regular bar so they do not open a phantom candle after the close.
 */
export function clampToSession(exchange: string, ts: number): number {
  const session = getSession(exchange, ts);
  if (!session) return ts;
  const secondOfDay = (((ts + session.offset) % DAY) + DAY) % DAY;
  return secondOfDay >= session.close ? ts - (secondOfDay - session.close) - 1 : ts;
}

/** True when a print happened before the regular session opened (pre-open auction, pre-market). */
export function isBeforeOpen(exchange: string, ts: number): boolean {
  const session = getSession(exchange, ts);
  if (!session) return false;
  return (((ts + session.offset) % DAY) + DAY) % DAY < session.open;
}

/** MCX trades until 23:30 IST, or 23:55 while New York is on standard time. */
export function mcxCloseSecond(ts: number): number {
  return usEasternOffset(ts) === -5 * 3600 ? 86100 : 84600;
}

/** Trading periods in seconds from local midnight. Extended ones only trade some instruments. */
function getTradingPeriods(
  exchange: string,
  ts: number
): { offset: number; periods: Array<{ start: number; end: number; extended?: boolean }> } | null {
  if (exchange === 'NSE' || exchange === 'BSE') {
    return { offset: IST_OFFSET, periods: [{ start: 32400, end: 55800 }] }; // pre-open auction included
  }
  if (exchange === 'MCX') {
    return { offset: IST_OFFSET, periods: [{ start: 32400, end: mcxCloseSecond(ts) }] };
  }
  if (exchange === 'US') {
    return {
      offset: usEasternOffset(ts),
      periods: [
        { start: 14400, end: 34200, extended: true },
        { start: 34200, end: 57600 },
        { start: 57600, end: 72000, extended: true },
      ],
    };
  }
  return null;
}

/**
 * True when a price is the last one of a finished session. Exchanges without fixed hours never close.
 *
 * Holidays need no calendar: on a normal day something on the exchange has traded since the open,
 * so `lastExchangeTrade` (the newest trade seen on any instrument) stays behind the open only when
 * the exchange is shut. An instrument that trades rarely is therefore not mistaken for a closed one.
 */
export function isMarketClosed(exchange: string, lastTrade: number, lastExchangeTrade: number, now: number): boolean {
  const hours = getTradingPeriods(exchange, now);
  if (!hours) return false;
  const local = now + hours.offset;
  const day = Math.floor(local / DAY);
  const weekday = (day + 4) % 7; // 1970-01-01 was a Thursday
  if (weekday === 0 || weekday === 6) return true;

  const second = local - day * DAY;
  const period = hours.periods.find((p) => second >= p.start && second < p.end);
  if (!period) return true;

  const startedAt = day * DAY + period.start - hours.offset;
  // Closing prices are stamped at the bell or seconds after it, and are not extended-hours trades
  if (period.extended) return lastTrade <= startedAt + 60;
  return Math.max(lastTrade, lastExchangeTrade) < startedAt;
}
