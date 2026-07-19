"""Upload H5 + APK 1.4.8 (TTS nickname trim). Password via POK_PASSWORD."""
import os
import sys
from pathlib import Path

import paramiko

ROOT = Path(r"C:\Users\123456\Projects\pok")
LOCAL = ROOT / "server" / "public"
REMOTE = "/root/pok/server/public"
HOST = os.environ.get("POK_HOST", "81.69.249.166")
USER = os.environ.get("POK_USER", "root")
PASSWORD = os.environ["POK_PASSWORD"]

FILES = [
    "index.html",
    "pok.html",
    "app.js",
    "voice.js",
    "styles.css",
    "voice_chat.js",
    "bot_names.js",
    "quick_chat.js",
    "sfx.js",
    "version.json",
]


def main() -> int:
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    c.connect(
        HOST,
        username=USER,
        password=PASSWORD,
        timeout=30,
        allow_agent=False,
        look_for_keys=False,
    )
    sftp = c.open_sftp()
    try:
        sftp.stat(f"{REMOTE}/app")
    except OSError:
        sftp.mkdir(f"{REMOTE}/app")
    for name in FILES:
        lp = LOCAL / name
        if not lp.exists():
            print("skip", name)
            continue
        sftp.put(str(lp), f"{REMOTE}/{name}")
        print("ok", name, lp.stat().st_size)
    apk = LOCAL / "app" / "pok-release.apk"
    print("uploading apk...", apk.stat().st_size)
    sftp.put(str(apk), f"{REMOTE}/app/pok-release.apk")
    sftp.close()
    _, stdout, stderr = c.exec_command(
        "cat /root/pok/server/public/version.json; echo ---; "
        "curl -sS http://127.0.0.1:8080/version.json; echo; echo ---; "
        "curl -sS http://127.0.0.1:8080/voice.js | grep -E '弃牌|跟注|获胜|丢了|ALL IN' | head -20; "
        "echo ---; curl -sSI http://127.0.0.1:8080/app/pok-release.apk | head -8"
    )
    print(stdout.read().decode("utf-8", "replace"))
    err = stderr.read().decode("utf-8", "replace")
    if err.strip():
        print("ERR", err[-2000:])
    c.close()
    print("DEPLOY_OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
