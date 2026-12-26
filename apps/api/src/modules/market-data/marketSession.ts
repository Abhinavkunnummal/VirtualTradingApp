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
