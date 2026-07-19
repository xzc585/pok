import json
import os
import tarfile
from pathlib import Path
import paramiko

ROOT = Path(r"C:\Users\123456\Projects\pok")
HOST = "81.69.249.166"
PASSWORD = os.environ["POK_PASSWORD"]

ver = {
    "versionCode": 13,
    "versionName": "1.4.5",
    "apkUrl": "http://81.69.249.166:8080/app/pok-release.apk",
    "force": False,
    "sizeBytes": 108289820,
    "notes": "真人破产结束弹排行榜；全员一致表决准备继续/开新一局；每人每会话最多补筹10次",
}
(ROOT / "server" / "public" / "version.json").write_text(
    json.dumps(ver, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
)

tar_path = ROOT / "pok-deploy.tar.gz"
with tarfile.open(tar_path, "w:gz") as tar:
    for rel in ["server/package.json", "server/package-lock.json", "server/tsconfig.json"]:
        p = ROOT / rel
        if p.exists():
            tar.add(p, arcname="pok/" + rel.replace("\\", "/"))
    for folder in ["server/src", "server/public"]:
        base = ROOT / folder
        for f in base.rglob("*"):
            if f.is_file() and "node_modules" not in f.parts and "dist" not in f.parts:
                arc = "pok/" + str(f.relative_to(ROOT)).replace("\\", "/")
                tar.add(f, arcname=arc)
print("tar", tar_path, tar_path.stat().st_size)

c = paramiko.SSHClient()
c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
c.connect(HOST, username="root", password=PASSWORD, timeout=30, allow_agent=False, look_for_keys=False)
print("connected")

def run(cmd, timeout=600):
    print(">>", cmd[:220])
    _, stdout, stderr = c.exec_command(cmd, timeout=timeout)
    out = stdout.read().decode("utf-8", "replace")
    err = stderr.read().decode("utf-8", "replace")
    code = stdout.channel.recv_exit_status()
    text = (out + ("\n" + err if err.strip() else "")).strip()
    if text:
        print(text[-4000:] if len(text) > 4000 else text)
    print("exit", code)
    return code, out

sftp = c.open_sftp()
sftp.put(str(tar_path), "/root/pok-deploy.tar.gz")
sftp.close()
print("uploaded tar")

run("mkdir -p /root/pok && tar -xzf /root/pok-deploy.tar.gz -C /root && ls /root/pok/server/src/room && ls /root/pok/server/public | head")
run("cd /root/pok/server && /usr/local/bin/npm config set registry https://registry.npmmirror.com && /usr/local/bin/npm install")
code, _ = run("cd /root/pok/server && /usr/local/bin/npm run build")
if code != 0:
    raise SystemExit("build failed")
run("systemctl restart pok-server; sleep 2; systemctl is-active pok-server; curl -sS http://127.0.0.1:8080/health")
run("grep -E 'session_choice|sessionEnded|MAX_REBUYS|sessionVotes' /root/pok/server/dist/protocol.js /root/pok/server/dist/room/RoomManager.js | head -20")
run("curl -sS http://127.0.0.1:8080/index.html | grep -E 'modalSessionEnd|session_choice|准备继续' | head -10")
run("cat /root/pok/server/public/version.json")
c.close()
print("SERVER_DEPLOY_OK")
