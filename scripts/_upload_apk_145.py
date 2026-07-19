import json
import os
from pathlib import Path
import paramiko

ROOT = Path(r"C:\Users\123456\Projects\pok")
apk_src = ROOT / "client" / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
apk_public = ROOT / "server" / "public" / "app" / "pok-release.apk"
apk_root = ROOT / "pok-release.apk"
ver_path = ROOT / "server" / "public" / "version.json"

size = apk_src.stat().st_size
apk_public.parent.mkdir(parents=True, exist_ok=True)
apk_public.write_bytes(apk_src.read_bytes())
apk_root.write_bytes(apk_src.read_bytes())

# verify QR in apk
import zipfile
with zipfile.ZipFile(apk_src) as z:
    hits = [n for n in z.namelist() if "pay_qr" in n]
print("APK size", size, "QR entries", hits)

ver = {
    "versionCode": 13,
    "versionName": "1.4.5",
    "apkUrl": "http://81.69.249.166:8080/app/pok-release.apk",
    "force": False,
    "sizeBytes": size,
    "notes": "真人破产结束弹排行榜；全员一致表决准备继续/开新一局；每人每会话最多补筹10次",
}
ver_path.write_text(json.dumps(ver, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(
    "81.69.249.166",
    username="root",
    password=os.environ["POK_PASSWORD"],
    timeout=30,
    allow_agent=False,
    look_for_keys=False,
)
sftp = c.open_sftp()
try:
    sftp.stat("/root/pok/server/public/app")
except OSError:
    sftp.mkdir("/root/pok/server/public/app")
print("uploading apk...")
sftp.put(str(apk_public), "/root/pok/server/public/app/pok-release.apk")
sftp.put(str(ver_path), "/root/pok/server/public/version.json")
sftp.close()
_, stdout, _ = c.exec_command(
    "ls -la /root/pok/server/public/app/pok-release.apk; cat /root/pok/server/public/version.json; "
    "curl -sSI http://127.0.0.1:8080/app/pok-release.apk | head -8; "
    "curl -sS http://127.0.0.1:8080/version.json"
)
print(stdout.read().decode("utf-8", "replace"))
c.close()
print("APK_UPLOAD_OK")
