import { timingSafeEqual } from 'crypto';
import { createServer, IncomingMessage } from 'http';
import { EventEmitter } from 'events';
import { AddressInfo } from 'net';
import { RawData, WebSocket, WebSocketServer as WSServer } from 'ws';

interface ClientInfo {
  ws: WebSocket;
  name: string;
}

interface DecodedPeerMessage {
  type: 'songLoaded' | 'playbackSync' | 'lineChanged' | 'playbackControl';
  payload: Record<string, unknown>;
}

const MAX_MESSAGE_BYTES = 2 * 1024 * 1024;
const AUTH_TIMEOUT_MS = 10_000;
const RATE_WINDOW_MS = 10_000;
const MAX_MESSAGES_PER_WINDOW = 400;
const MESSAGE_TYPES = new Set(['songLoaded', 'playbackSync', 'lineChanged', 'playbackControl']);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function safeEqual(actual: string, expected: string): boolean {
  const actualBuffer = Buffer.from(actual, 'utf8');
  const expectedBuffer = Buffer.from(expected, 'utf8');
  return actualBuffer.length === expectedBuffer.length && timingSafeEqual(actualBuffer, expectedBuffer);
}

function isFiniteNumber(value: unknown, min: number, max: number): value is number {
  return typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max;
}

function isBoundedText(value: unknown, maxLength: number, allowEmpty = true): value is string {
  return typeof value === 'string' && value.length <= maxLength && (allowEmpty || value.trim().length > 0);
}

function isValidPeerMessage(message: DecodedPeerMessage): boolean {
  const payload = message.payload;
  switch (message.type) {
    case 'songLoaded': {
      if (!isRecord(payload.song) || !Array.isArray(payload.lyrics) || payload.lyrics.length > 5000) return false;
      if (!isBoundedText(payload.song.title, 500, false) || !isBoundedText(payload.song.artist, 500)) return false;
      return payload.lyrics.every((line) => {
        if (!isRecord(line)) return false;
        return isFiniteNumber(line.time, 0, 86_400)
          && isBoundedText(line.text, 2000)
          && (line.translation === undefined || isBoundedText(line.translation, 2000));
      });
    }
    case 'playbackSync':
      return isFiniteNumber(payload.currentTime, 0, 86_400)
        && typeof payload.isPlaying === 'boolean'
        && (payload.lineProgress === undefined || isFiniteNumber(payload.lineProgress, 0, 1));
    case 'lineChanged':
      return Number.isInteger(payload.lineIndex)
        && isFiniteNumber(payload.lineIndex, -1, 4999)
        && isFiniteNumber(payload.currentTime, 0, 86_400);
    case 'playbackControl':
      return payload.action === 'play' || payload.action === 'pause' || payload.action === 'stop';
  }
}

function decodePeerMessage(parsed: Record<string, unknown>): DecodedPeerMessage | null {
  if (typeof parsed.type !== 'string' || !MESSAGE_TYPES.has(parsed.type)) return null;

  let payload: unknown = parsed.payload;
  if (typeof payload === 'string') {
    if (payload.length > MAX_MESSAGE_BYTES * 2 || payload.length % 4 !== 0
        || !/^[A-Za-z0-9+/]*={0,2}$/.test(payload)) return null;
    try {
      payload = JSON.parse(Buffer.from(payload, 'base64').toString('utf8'));
    } catch {
      return null;
    }
  }
  if (!isRecord(payload)) return null;

  const message = { type: parsed.type, payload } as DecodedPeerMessage;
  return isValidPeerMessage(message) ? message : null;
}

export class WebSocketServer extends EventEmitter {
  private httpServer: ReturnType<typeof createServer> | null = null;
  private wss: WSServer | null = null;
  private clients: Map<string, ClientInfo> = new Map();
  private isRunning = false;
  private clientIdCounter = 0;

  constructor(
    private readonly port: number,
    private readonly pairCodeProvider: () => string,
  ) {
    super();
  }

  start(): void {
    if (this.isRunning || this.httpServer) return;

    this.httpServer = createServer((_request, response) => {
      response.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      response.end('Not Found');
    });
    this.wss = new WSServer({
      server: this.httpServer,
      maxPayload: MAX_MESSAGE_BYTES,
      perMessageDeflate: false,
      clientTracking: false,
    });

    this.wss.on('connection', (ws: WebSocket, req: IncomingMessage) => this.handleConnection(ws, req));
    this.httpServer.on('error', (error: Error) => this.emit('error', error));
    this.httpServer.listen(this.port, '0.0.0.0', () => {
      this.isRunning = true;
      this.emit('listening', this.getListeningPort());
      console.log(`[WebSocketServer] 启动在端口 ${this.getListeningPort()}`);
    });
  }

  private handleConnection(ws: WebSocket, req: IncomingMessage): void {
    const clientId = `client_${++this.clientIdCounter}`;
    let authenticated = false;
    let deviceName = '未知设备';
    let rateWindowStarted = Date.now();
    let messageCount = 0;
    const authTimer = setTimeout(() => ws.close(1008, 'Pairing required'), AUTH_TIMEOUT_MS);

    console.log(`[WebSocketServer] 待配对连接: ${req.socket.remoteAddress ?? 'unknown'}`);

    ws.on('message', (rawData: RawData) => {
      const now = Date.now();
      if (now - rateWindowStarted >= RATE_WINDOW_MS) {
        rateWindowStarted = now;
        messageCount = 0;
      }
      messageCount += 1;
      if (messageCount > MAX_MESSAGES_PER_WINDOW) {
        ws.close(1008, 'Rate limit exceeded');
        return;
      }

      let parsed: unknown;
      try {
        parsed = JSON.parse(rawData.toString());
      } catch {
        ws.close(1007, 'Invalid JSON');
        return;
      }
      if (!isRecord(parsed)) {
        ws.close(1008, 'Invalid message');
        return;
      }

      if (!authenticated) {
        const suppliedCode = typeof parsed.pairCode === 'string' ? parsed.pairCode.trim() : '';
        const expectedCode = this.pairCodeProvider().trim();
        if (parsed.type !== 'identify' || !expectedCode || !safeEqual(suppliedCode, expectedCode)) {
          ws.send(JSON.stringify({ type: 'identified', ok: false, error: '配对码错误' }));
          ws.close(1008, 'Pairing failed');
          return;
        }

        authenticated = true;
        clearTimeout(authTimer);
        deviceName = isBoundedText(parsed.name, 80, false) ? parsed.name.trim() : '未知设备';
        this.clients.set(clientId, { ws, name: deviceName });
        ws.send(JSON.stringify({ type: 'identified', ok: true }));
        this.emit('connection', true, deviceName);
        console.log(`[WebSocketServer] 已配对: ${deviceName}`);
        return;
      }

      const message = decodePeerMessage(parsed);
      if (!message) {
        ws.close(1008, 'Invalid peer message');
        return;
      }
      this.emit('message', message);
    });

    ws.on('close', () => {
      clearTimeout(authTimer);
      if (!authenticated) return;
      this.clients.delete(clientId);
      if (this.clients.size === 0) this.emit('connection', false, deviceName);
      console.log(`[WebSocketServer] 断开: ${deviceName}`);
    });

    ws.on('error', (error: Error) => {
      console.error(`[WebSocketServer] 连接错误 ${clientId}:`, error.message);
    });
  }

  stop(): void {
    if (!this.httpServer) return;
    this.disconnectAll(1001, 'Server stopping');
    this.wss?.close();
    this.wss = null;
    this.httpServer.close();
    this.httpServer = null;
    this.isRunning = false;
  }

  disconnectAll(code = 1012, reason = 'Server restart'): void {
    this.clients.forEach(({ ws }) => {
      try { ws.close(code, reason); } catch { /* connection already closed */ }
    });
    this.clients.clear();
  }

  getConnectedCount(): number {
    return this.clients.size;
  }

  getListeningPort(): number {
    const address = this.httpServer?.address();
    return address && typeof address !== 'string' ? (address as AddressInfo).port : this.port;
  }

  broadcast(data: unknown): void {
    const serialized = JSON.stringify(data);
    this.clients.forEach(({ ws }) => {
      if (ws.readyState === WebSocket.OPEN) ws.send(serialized);
    });
  }
}
