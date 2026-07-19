import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { WebSocketServer } from 'ws';
import { AVATAR_DIR, ensureAvatarDir } from './avatarStore.js';
import { RoomManager } from './room/RoomManager.js';

const PORT = Number(process.env.PORT || 8080);
const __dirname = path.dirname(fileURLToPath(import.meta.url));
/** 生产：dist/../public；开发：src/../public */
const PUBLIC_DIR = path.resolve(__dirname, '../public');

ensureAvatarDir();

const MIME: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.txt': 'text/plain; charset=utf-8',
  '.wav': 'audio/wav',
  '.mp3': 'audio/mpeg',
  '.apk': 'application/vnd.android.package-archive',
};

function safePublicFile(urlPath: string): string | null {
  let rel = decodeURIComponent(urlPath.split('?')[0] || '/');
  if (rel === '/' || rel === '') rel = '/index.html';
  // 禁止路径穿越
  const file = path.normalize(path.join(PUBLIC_DIR, rel));
  if (!file.startsWith(PUBLIC_DIR)) return null;
  return file;
}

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

  // H5 静态页（iPhone Safari / 浏览器）
  const file = safePublicFile(url.pathname);
  if (file && fs.existsSync(file) && fs.statSync(file).isFile()) {
    const ext = path.extname(file).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Cache-Control': ext === '.html' ? 'no-cache' : 'public, max-age=300',
    });
    fs.createReadStream(file).pipe(res);
    return;
  }

  // SPA 回退
  const index = path.join(PUBLIC_DIR, 'index.html');
  if (fs.existsSync(index)) {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-cache' });
    fs.createReadStream(index).pipe(res);
    return;
  }

  res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('德州扑克服务运行中。请使用 WebSocket 连接 /ws，或部署 public/ 下的 H5。');
});

const wss = new WebSocketServer({
  server,
  path: '/ws',
  maxPayload: 256 * 1024,
});
const rooms = new RoomManager();

wss.on('connection', (ws) => {
  rooms.attach(ws);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[pok-server] listening on http://0.0.0.0:${PORT}`);
  console.log(`[pok-server] websocket ws://0.0.0.0:${PORT}/ws`);
  console.log(`[pok-server] h5 ${PUBLIC_DIR}`);
  console.log(`[pok-server] avatars ${AVATAR_DIR}`);
});
