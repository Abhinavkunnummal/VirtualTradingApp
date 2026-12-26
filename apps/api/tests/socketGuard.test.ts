import http from 'http';
import { AddressInfo } from 'net';
import { settleOnFailure } from '../src/modules/market-data/socketGuard';

describe('settleOnFailure', () => {
  const connect = async (onUpgrade: (socket: any) => void, timeoutMs?: number) => {
    const sockets: any[] = [];
    const server = http.createServer();
    server.on('upgrade', (_req, socket) => {
      sockets.push(socket);
      onUpgrade(socket);
    });
    await new Promise<void>((resolve) => server.listen(0, resolve));
    const ws = new WebSocket(`ws://127.0.0.1:${(server.address() as AddressInfo).port}`);
    const events: string[] = [];
    await new Promise<void>((resolve) => {
      ws.onerror = () => events.push('error');
      ws.onclose = () => {
        events.push('close');
        resolve();
      };
      settleOnFailure(ws, timeoutMs);
    });
    await new Promise((resolve) => setTimeout(resolve, 100));
    sockets.forEach((s) => s.destroy());
    await new Promise((resolve) => server.close(resolve));
    return events;
  };

  it('reports a refused handshake as closed, so callers reconnect', async () => {
    const events = await connect((s) => s.end('HTTP/1.1 451 Unavailable\r\nContent-Length: 0\r\n\r\n'));
    expect(events).toEqual(['error', 'close']);
  });

  it('gives up on a handshake that never completes', async () => {
    expect(await connect(() => undefined, 200)).toEqual(['error', 'close']);
  });
});
