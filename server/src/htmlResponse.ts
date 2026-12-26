import { createHash } from 'node:crypto';
import { readFile, stat } from 'node:fs/promises';
import type { IncomingMessage, ServerResponse } from 'node:http';
import { promisify } from 'node:util';
import { gzip } from 'node:zlib';

const compress = promisify(gzip);

async function loadPage(filename: string) {
  const raw = await readFile(filename);
  const etag = 'W/"' + createHash('sha256').update(raw).digest('hex') + '"';
  return { raw, etag, compressed: await compress(raw) };
}

// The HTML bundles may be atomically replaced while a table is active.
// Share one in-flight read and compression per file revision across visitors.
const pages = new Map<string, { revision: string; page: ReturnType<typeof loadPage> }>();

async function currentPage(filename: string) {
  const info = await stat(filename, { bigint: true });
  const revision = [info.ino, info.size, info.mtimeNs, info.ctimeNs].join(':');
  const existing = pages.get(filename);
  if (existing?.revision === revision) return existing.page;
  if (pages.size >= 4) pages.delete(pages.keys().next().value!);
  const page = loadPage(filename);
  pages.set(filename, { revision, page });
  try {
    return await page;
  } catch (err) {
    if (pages.get(filename)?.page === page) pages.delete(filename);
    throw err;
  }
}

function acceptsGzip(header = ''): boolean {
  let wildcard = false;
  for (const item of header.toLowerCase().split(',')) {
    const [encoding, quality] = item.trim().split(/\s*;\s*q\s*=\s*/);
    const enabled = quality === undefined || Number(quality) > 0;
    if (encoding === 'gzip') return enabled;
    if (encoding === '*') wildcard = enabled;
  }
  return wildcard;
}

export async function serveHtml(req: IncomingMessage, res: ServerResponse, filename: string): Promise<void> {
  const { raw, compressed, etag } = await currentPage(filename);
  res.setHeader('Cache-Control', 'no-cache');
  res.setHeader('Vary', 'Accept-Encoding');
  res.setHeader('ETag', etag);
  const tags = req.headers['if-none-match']?.split(',').map(t => t.trim().replace(/^W\//, ''));
  if ((req.method === 'GET' || req.method === 'HEAD') &&
      (tags?.includes('*') || tags?.includes(etag.slice(2)))) {
    res.writeHead(304);
    res.end();
    return;
  }
  const zipped = acceptsGzip(req.headers['accept-encoding']);
  if (zipped) res.setHeader('Content-Encoding', 'gzip');
  const body = zipped ? compressed : raw;
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Content-Length': body.length });
  res.end(req.method === 'HEAD' ? undefined : body);
}
