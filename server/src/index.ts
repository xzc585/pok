import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { WebSocketServer } from 'ws';
import { AVATAR_DIR, ensureAvatarDir } from './avatarStore.js';
import { RoomManager } from './room/RoomManager.js';
import { serveHtml } from './htmlResponse.js';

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

function httpGetBuffer(
  src: string,
): Promise<{ status: number; contentType: string; buf: Buffer }> {
  return new Promise((resolve, reject) => {
    const lib = src.startsWith('https') ? https : http;
    const req = lib.get(
      src,
      {
        headers: {
          'User-Agent':
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
          Accept: 'audio/mpeg,audio/*;q=0.9,*/*;q=0.8',
          Referer: 'https://fanyi.baidu.com/',
        },
        timeout: 8000,
      },
      (resp) => {
        const chunks: Buffer[] = [];
        resp.on('data', (c) => chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c)));
        resp.on('end', () => {
          resolve({
            status: resp.statusCode || 0,
            contentType: String(resp.headers['content-type'] || ''),
            buf: Buffer.concat(chunks),
          });
        });
      },
    );
    req.on('error', reject);
    req.on('timeout', () => {
      req.destroy();
      reject(new Error('timeout'));
    });
  });
}

async function proxyTts(
  text: string,
  per: number,
  spd: number,
): Promise<{ buf: Buffer; contentType: string } | null> {
  const q = encodeURIComponent(text);
  const candidates = [
    `https://tts.baidu.com/text2audio?lan=zh&ie=UTF-8&spd=${spd}&per=${per}&source=web&text=${q}`,
    `https://fanyi.baidu.com/gettts?lan=zh&text=${q}&spd=${spd}&source=web`,
    `https://dict.youdao.com/dictvoice?audio=${q}&le=zh`,
  ];
  for (const src of candidates) {
    try {
      const resp = await httpGetBuffer(src);
      if (resp.status < 200 || resp.status >= 300) continue;
      const ctype = resp.contentType.toLowerCase();
      const buf = resp.buf;
      if (buf.length < 80) continue;
      // 百度失败时常返回 json/html
      if (
        ctype.includes('json') ||
        ctype.includes('html') ||
        ctype.includes('text/plain')
      ) {
        continue;
      }
      // 再看文件头：mp3/ID3 或 MPEG frame
      const head = buf.subarray(0, 4).toString('binary');
      const looksAudio =
        head.startsWith('ID3') ||
        buf[0] === 0xff ||
        ctype.includes('audio') ||
        src.includes('youdao');
      if (!looksAudio) continue;
      return {
        buf,
        contentType: ctype.includes('audio')
          ? ctype
          : 'audio/mpeg',
      };
    } catch {
      /* try next */
    }
  }
  return null;
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);

  if (url.pathname === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true, service: 'pok-server' }));
    return;
  }

  // H5 云端 TTS 中转：国产浏览器常无 speechSynthesis
  if (url.pathname === '/tts') {
    const raw = (url.searchParams.get('text') || '').trim().slice(0, 80);
    if (!raw) {
      res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('missing text');
      return;
    }
    const per = Math.max(0, Math.min(4, Number(url.searchParams.get('per') || 0) || 0));
    const spd = Math.max(1, Math.min(9, Number(url.searchParams.get('spd') || 5) || 5));
    void proxyTts(raw, per, spd).then((out) => {
      if (!out) {
        res.writeHead(502, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('tts unavailable');
        return;
      }
      res.writeHead(200, {
        'Content-Type': out.contentType,
        'Cache-Control': 'public, max-age=120',
        'Access-Control-Allow-Origin': '*',
      });
      res.end(out.buf);
    });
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
  const requested = safePublicFile(url.pathname);
  const file = requested && fs.statSync(requested, { throwIfNoEntry: false })?.isFile()
    ? requested : null;
  if (file && path.extname(file).toLowerCase() !== '.html') {
    const ext = path.extname(file).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Cache-Control': path.basename(file) === 'version.json' ? 'no-store' : 'public, max-age=300',
    });
    fs.createReadStream(file).pipe(res);
    return;
  }

  // 两个 HTML 入口与 SPA 回退共用压缩和缓存校验。
  const index = file ?? path.join(PUBLIC_DIR, 'index.html');
  if (file || fs.existsSync(index)) {
    void serveHtml(req, res, index).catch(() => {
      if (res.destroyed || res.writableEnded) return;
      res.writeHead(503, { 'Cache-Control': 'no-store' });
      res.end('Page temporarily unavailable');
    });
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

wss.on('error', (err) => {
  console.error('[pok-server] wss error', err);
});

process.on('uncaughtException', (err) => {
  console.error('[pok-server] uncaughtException', err);
});
process.on('unhandledRejection', (reason) => {
  console.error('[pok-server] unhandledRejection', reason);
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[pok-server] listening on http://0.0.0.0:${PORT}`);
  console.log(`[pok-server] websocket ws://0.0.0.0:${PORT}/ws`);
  console.log(`[pok-server] h5 ${PUBLIC_DIR}`);
  console.log(`[pok-server] avatars ${AVATAR_DIR}`);
});
