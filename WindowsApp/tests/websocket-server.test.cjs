const assert = require('node:assert/strict');
const { once } = require('node:events');
const test = require('node:test');
const WebSocket = require('ws');
const { WebSocketServer } = require('../dist/main/WebSocketServer.js');

test('WebSocket 必须配对后才转发受校验的消息', async (context) => {
  const server = new WebSocketServer(0, () => '246810');
  context.after(() => server.stop());
  const listening = once(server, 'listening');
  server.start();
  const [port] = await listening;

  const unauthorized = new WebSocket(`ws://127.0.0.1:${port}`);
  await once(unauthorized, 'open');
  unauthorized.send(JSON.stringify({
    type: 'playbackSync',
    payload: Buffer.from(JSON.stringify({ currentTime: 1, isPlaying: true, lineProgress: 0.2 })).toString('base64'),
  }));
  const [unauthorizedCode] = await once(unauthorized, 'close');
  assert.equal(unauthorizedCode, 1008);
  assert.equal(server.getConnectedCount(), 0);

  const authorized = new WebSocket(`ws://127.0.0.1:${port}`);
  await once(authorized, 'open');
  const identified = once(authorized, 'message');
  authorized.send(JSON.stringify({ type: 'identify', name: '测试手机', pairCode: '246810' }));
  const [identifiedData] = await identified;
  assert.deepEqual(JSON.parse(identifiedData.toString()), { type: 'identified', ok: true });
  assert.equal(server.getConnectedCount(), 1);

  const received = once(server, 'message');
  authorized.send(JSON.stringify({
    type: 'playbackSync',
    payload: Buffer.from(JSON.stringify({ currentTime: 12.5, isPlaying: true, lineProgress: 0.4 })).toString('base64'),
  }));
  const [message] = await received;
  assert.deepEqual(message, {
    type: 'playbackSync',
    payload: { currentTime: 12.5, isPlaying: true, lineProgress: 0.4 },
  });

  authorized.close();
  await once(authorized, 'close');
});
