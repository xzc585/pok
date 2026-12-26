import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdtemp, rmdir, unlink, writeFile } from 'node:fs/promises';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { gunzipSync } from 'node:zlib';
import { serveHtml } from './htmlResponse.js';

test('HTML 按请求协商 gzip，支持 HEAD 和 ETag，内容变更后不复用旧响应', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'pok-html-'));
  const file = join(dir, 'index.html');
  const html = Buffer.from('<p>牌局回顾</p>'.repeat(2048));
  await writeFile(file, html);
  const server = http.createServer((req, res) => {
    serveHtml(req, res, file).catch(err => res.destroy(err));
  });
  t.after(async () => {
    server.close();
    await unlink(file);
    await rmdir(dir);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  const url = `http://127.0.0.1:${address.port}/`;
  // 读取原始字节，避免客户端自动解压掩盖 Content-Encoding 错误。
  function request(headers: http.OutgoingHttpHeaders = {}, method = 'GET') {
    return new Promise<{ status?: number; headers: http.IncomingHttpHeaders; body: Buffer }>((resolve, reject) => {
      http.request(url, { headers, method, agent: false }, res => {
        const parts: Buffer[] = [];
        res.on('data', chunk => parts.push(chunk));
        res.on('error', reject);
        res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: Buffer.concat(parts) }));
      }).on('error', reject).end();
    });
  }

  for (const headers of [{}, { 'Accept-Encoding': 'br, gzip;q=0, identity' }]) {
    const plain = await request(headers);
    assert.equal(plain.status, 200);
    assert.equal(plain.headers['content-encoding'], undefined);
    assert.equal(plain.headers['cache-control'], 'no-cache');
    assert.ok(plain.body.equals(html), '未压缩的响应应与 HTML 文件逐字节相同');
  }
  const gzip = { 'Accept-Encoding': 'br, gzip' };
  const zipped = await request(gzip);
  assert.equal(zipped.status, 200);
  assert.equal(zipped.headers['content-encoding'], 'gzip');
  assert.match(zipped.headers.vary ?? '', /\baccept-encoding\b/i);
  assert.equal(zipped.headers['cache-control'], 'no-cache');
  assert.ok(gunzipSync(zipped.body).equals(html), 'gzip 解压后应与 HTML 文件逐字节相同');
  const etag = zipped.headers.etag;
  assert.ok(etag);
  const head = await request(gzip, 'HEAD');
  assert.equal(head.status, 200);
  assert.equal(head.headers.etag, etag);
  assert.equal(head.body.length, 0);
  const conditional = { ...gzip, 'If-None-Match': etag };
  const cached = await request(conditional);
  assert.equal(cached.status, 304);
  assert.equal(cached.body.length, 0);

  const updated = Buffer.concat([html, Buffer.from('<p>新一局</p>')]);
  await writeFile(file, updated);
  const fresh = await request(conditional);
  assert.equal(fresh.status, 200);
  assert.ok(fresh.headers.etag && fresh.headers.etag !== etag);
  assert.ok(gunzipSync(fresh.body).equals(updated), '文件变更后应返回更新的 HTML');
});
