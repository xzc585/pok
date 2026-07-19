"""Upload server public + optionally rebuild note. Password via POK_PASSWORD."""
import os
import sys
from pathlib import Path

import paramiko

HOST = os.environ.get("POK_HOST", "81.69.249.166")
USER = os.environ.get("POK_USER", "root")
PASSWORD = os.environ["POK_PASSWORD"]
ROOT = Path(__file__).resolve().parents[1]
LOCAL_PUBLIC = ROOT / "server" / "public"
REMOTE_PUBLIC = "/root/pok/server/public"
LOCAL_SRC = ROOT / "server" / "src"
REMOTE_SRC = "/root/pok/server/src"


def put_dir(sftp, local: Path, remote: str, names: list[str]) -> None:
    for name in names:
        lp = local / name
        if not lp.exists():
            print("skip", name)
            continue
        if lp.is_dir():
            continue
        sftp.put(str(lp), f"{remote}/{name}")
        print("ok", name, lp.stat().st_size)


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
    put_dir(
        sftp,
        LOCAL_PUBLIC,
        REMOTE_PUBLIC,
        [
            "index.html",
            "app.js",
            "voice.js",
            "styles.css",
            "voice_chat.js",
            "bot_names.js",
            "quick_chat.js",
            "sfx.js",
            "version.json",
        ],
    )
    # sync game sources then rebuild on server
    for rel in [
        "game/PokerEngine.ts",
        "game/PokerEngine.test.ts",
        "protocol.ts",
        "room/RoomManager.ts",
    ]:
        lp = LOCAL_SRC / rel
        if lp.exists():
            remote = f"{REMOTE_SRC}/{rel}".replace("\\", "/")
            # ensure parent
            client.exec_command(f"mkdir -p {remote.rsplit('/', 1)[0]}")
            sftp.put(str(lp), remote)
            print("src", rel)
    sftp.close()
    cmd = (
        "cd /root/pok/server && "
        "/usr/local/bin/npm run build && "
        "systemctl restart pok-server && sleep 1 && "
        "curl -sS http://127.0.0.1:8080/health"
    )
    _i, out, err = client.exec_command(cmd, timeout=180)
    print(out.read().decode("utf-8", "replace")[-3000:])
    e = err.read().decode("utf-8", "replace")
    if e.strip():
        print(e[-1500:])
    client.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
