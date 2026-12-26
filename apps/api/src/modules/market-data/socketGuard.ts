/**
 * Guarantees that `onclose` runs exactly once for a socket that fails or never finishes connecting.
 * Node's WebSocket can emit only `error` when the handshake is refused, and nothing at all while it
 * hangs, so reconnect logic that relies on `close` would otherwise wait forever.
 * Call after assigning `onerror` and `onclose`.
 */
export function settleOnFailure(ws: WebSocket, connectTimeoutMs = 10000): void {
  const { onerror, onclose } = ws;
  let settled = false;
  const settle = (event: any) => {
    if (settled) return;
    settled = true;
    clearTimeout(timer);
    onclose?.call(ws, event);
  };
  const fail = (event: any) => {
    if (settled) return;
    onerror?.call(ws, event);
    settle(event);
    try {
      ws.close();
    } catch {
      // already closed
    }
  };
  const timer = setTimeout(() => {
    if (ws.readyState !== WebSocket.OPEN) fail({ type: 'error', message: 'Connection timed out' });
  }, connectTimeoutMs);
  timer.unref?.();
  ws.onerror = fail;
  ws.onclose = settle;
}
