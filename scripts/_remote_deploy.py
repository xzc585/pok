"""One-shot remote deploy helper. Do not commit secrets; pass via env."""
import os
import sys
import time

import paramiko

HOST = os.environ.get("POK_HOST", "81.69.249.166")
USER = os.environ.get("POK_USER", "root")
PASSWORD = os.environ["POK_PASSWORD"]


def main() -> int:
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    print("connecting", HOST)
    client.connect(
        HOST,
        username=USER,
        password=PASSWORD,
        timeout=30,
        allow_agent=False,
        look_for_keys=False,
    )
    print("connected")

    def run(cmd: str, timeout: int = 600) -> tuple[int, str, str]:
        print(">>", cmd)
        _stdin, stdout, stderr = client.exec_command(cmd, timeout=timeout)
        out = stdout.read().decode("utf-8", errors="replace")
        err = stderr.read().decode("utf-8", errors="replace")
        code = stdout.channel.recv_exit_status()
        text = (out + ("\n" + err if err.strip() else "")).strip()
        if text:
            print(text[-5000:] if len(text) > 5000 else text)
        print("exit", code)
        return code, out, err

    # upload latest package
    local_tar = os.environ.get(
        "POK_TAR", os.path.join(os.path.dirname(__file__), "..", "pok-deploy.tar.gz")
    )
    local_tar = os.path.abspath(local_tar)
    print("uploading", local_tar)
    sftp = client.open_sftp()
    sftp.put(local_tar, "/root/pok-deploy.tar.gz")
    sftp.close()
    run(
        "rm -rf /root/pok && mkdir -p /root && tar -xzf /root/pok-deploy.tar.gz -C /root && ls /root/pok/server"
    )

    run("cat /etc/redhat-release; uname -m")
    run("command -v node; /usr/local/bin/node -v; command -v npm; /usr/local/bin/npm -v")
    run("curl -I -m 15 https://npmmirror.com 2>&1 | head -8")

    # Install Node 20 from npmmirror binary (CentOS 7 friendly)
    install_node = r"""
set -e
if command -v node >/dev/null 2>&1; then
  VER=$(node -v | sed 's/v//')
  MAJOR=$(echo "$VER" | cut -d. -f1)
  if [ "$MAJOR" -ge 18 ]; then
    echo "Node already ok: $(node -v)"
    exit 0
  fi
fi
cd /tmp
ARCH=$(uname -m)
case "$ARCH" in
  x86_64) NODEARCH=x64 ;;
  aarch64) NODEARCH=arm64 ;;
  *) echo "unsupported arch $ARCH"; exit 1 ;;
esac
# CentOS 7 glibc 仅兼容 Node 16
VER=16.20.2
FILE=node-v${VER}-linux-${NODEARCH}.tar.xz
URL1=https://npmmirror.com/mirrors/node/v${VER}/${FILE}
URL2=https://nodejs.org/dist/v${VER}/${FILE}
rm -f "$FILE"
if ! curl -fL --retry 3 -o "$FILE" "$URL1"; then
  curl -fL --retry 3 -o "$FILE" "$URL2"
fi
# 清理可能残留的高版本 node
rm -rf /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx /usr/local/lib/node_modules 2>/dev/null || true
tar -xJf "$FILE" -C /usr/local --strip-components=1
/usr/local/bin/node -v
/usr/local/bin/npm -v
"""
    code, _, _ = run(install_node, timeout=600)
    if code != 0:
        print("Node install failed")
        client.close()
        return 1

    run("cd /root/pok/server && /usr/local/bin/npm config set registry https://registry.npmmirror.com && /usr/local/bin/npm install")
    run("cd /root/pok/server && /usr/local/bin/npm run build")
    # skip node install if already present and working
    # (install block above may no-op)

    # systemd unit
    unit = r"""
cat >/etc/systemd/system/pok-server.service <<'EOF'
[Unit]
Description=POK Texas Hold'em Server
After=network.target

[Service]
Type=simple
WorkingDirectory=/root/pok/server
Environment=PORT=8080
Environment=NODE_ENV=production
ExecStart=/usr/local/bin/node /root/pok/server/dist/index.js
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable pok-server
systemctl restart pok-server
sleep 2
systemctl status pok-server --no-pager || true
"""
    run(unit)

    # firewall / iptables
    run("systemctl start firewalld 2>/dev/null || true")
    run("firewall-cmd --permanent --add-port=8080/tcp 2>/dev/null; firewall-cmd --reload 2>/dev/null || true")
    run("iptables -I INPUT -p tcp --dport 8080 -j ACCEPT 2>/dev/null || true")
    # persist iptables if tool exists
    run("service iptables save 2>/dev/null || true")

    time.sleep(1)
    code, out, _ = run("curl -sS http://127.0.0.1:8080/health")
    run("ss -lntp | grep 8080 || netstat -lntp 2>/dev/null | grep 8080 || true")

    client.close()
    if '"ok":true' in out.replace(" ", "") or '"ok": true' in out:
        print("\nSUCCESS: http://%s:8080/health" % HOST)
        return 0
    print("\nDeploy finished but health check unexpected:", out)
    return 1


if __name__ == "__main__":
    sys.exit(main())
