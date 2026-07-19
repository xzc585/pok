"""Upload H5 static files to server public/. Password via POK_PASSWORD."""
import os
import sys
from pathlib import Path

import paramiko

HOST = os.environ.get("POK_HOST", "81.69.249.166")
USER = os.environ.get("POK_USER", "root")
PASSWORD = os.environ["POK_PASSWORD"]
LOCAL = Path(__file__).resolve().parents[1] / "server" / "public"
REMOTE = "/root/pok/server/public"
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
    "images/pay_qr.jpg",
]


def main() -> int:
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(
        HOST,
        username=USER,
        password=PASSWORD,
        timeout=30,
        allow_agent=False,
        look_for_keys=False,
    )
    sftp = client.open_sftp()
    try:
        sftp.stat(f"{REMOTE}/images")
    except OSError:
        sftp.mkdir(f"{REMOTE}/images")
    for name in FILES:
        lp = LOCAL / name
        if not lp.exists():
            print("skip missing", name)
            continue
        remote = f"{REMOTE}/{name.replace(chr(92), '/')}"
        sftp.put(str(lp), remote)
        print("ok", name, lp.stat().st_size)
    sftp.close()
    _stdin, stdout, stderr = client.exec_command(
        "curl -sS http://127.0.0.1:8080/index.html | grep -E 'rebuy-qr|pay_qr|女声1|voiceSelect' | head -15; "
        "curl -sSI http://127.0.0.1:8080/images/pay_qr.jpg | head -8"
    )
    print(stdout.read().decode("utf-8", "replace"))
    err = stderr.read().decode("utf-8", "replace")
    if err.strip():
        print(err)
    client.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
