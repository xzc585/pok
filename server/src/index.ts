import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { WebSocketServer } from 'ws';
import { AVATAR_DIR, ensureAvatarDir } from './avatarStore.js';
import { RoomManager } from './room/RoomManager.js';

const PORT = Number(process.env.PORT || 8080);
const __dirname = path.dirname(fileURLToPath(import.meta.url));

ensureAvatarDir();

const MIME: Record<string, string> = {
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.webp': 'image/webp',
};

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);

  if (url.pathname === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true, service: 'pok-server' }));
    return;
  }

  if (url.pathname.startsWith('/avatars/')) {
    const name = path.basename(url.pathname);
    if (!/^[\w.-]+$/.test(name)) {
      res.writeHead(400);
      res.end('bad name');
      return;
    }
    const file = path.join(AVATAR_DIR, name);
    if (!file.startsWith(AVATAR_DIR) || !fs.existsSync(file)) {
      res.writeHead(404);
      res.end('not found');
      return;
    }
    const ext = path.extname(file).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Cache-Control': 'public, max-age=3600',
      'Access-Control-Allow-Origin': '*',
    });
    fs.createReadStream(file).pipe(res);
    return;
  }

  res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('德州扑克服务运行中。请使用 WebSocket 连接 /ws');
});

const wss = new WebSocketServer({ server, path: '/ws' });
const rooms = new RoomManager();

wss.on('connection', (ws) => {
  rooms.attach(ws);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[pok-server] listening on http://0.0.0.0:${PORT}`);
  console.log(`[pok-server] websocket ws://0.0.0.0:${PORT}/ws`);
  console.log(`[pok-server] avatars ${AVATAR_DIR}`);
  void __dirname;
});
