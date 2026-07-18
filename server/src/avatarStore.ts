import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const AVATAR_DIR = path.resolve(__dirname, '../uploads/avatars');

const MAX_BYTES = 120_000; // ~120KB after client compress

export function ensureAvatarDir(): void {
  fs.mkdirSync(AVATAR_DIR, { recursive: true });
}

export function saveAvatarBase64(
  playerId: string,
  data: string,
  mime = 'image/jpeg'
): { ok: true; url: string } | { ok: false; error: string } {
  ensureAvatarDir();
  const clean = data.replace(/^data:[^;]+;base64,/, '').replace(/\s/g, '');
  let buf: Buffer;
  try {
    buf = Buffer.from(clean, 'base64');
  } catch {
    return { ok: false, error: '图片数据无效' };
  }
  if (buf.length < 32) return { ok: false, error: '图片太小' };
  if (buf.length > MAX_BYTES) return { ok: false, error: '图片过大，请压缩后再传' };

  const ext = mime.includes('png') ? 'png' : 'jpg';
  // 清理该玩家旧头像
  for (const e of ['jpg', 'png', 'jpeg', 'webp']) {
    const old = path.join(AVATAR_DIR, `${playerId}.${e}`);
    if (fs.existsSync(old)) fs.unlinkSync(old);
  }
  const file = `${playerId}.${ext}`;
  fs.writeFileSync(path.join(AVATAR_DIR, file), buf);
  const url = `/avatars/${file}?t=${Date.now()}`;
  return { ok: true, url };
}
