import os
import paramiko

client = paramiko.SSHClient()
client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
client.connect(
    os.environ["POK_HOST"],
    username=os.environ.get("POK_USER", "root"),
    password=os.environ["POK_PASSWORD"],
    timeout=20,
    allow_agent=False,
    look_for_keys=False,
)

def run(cmd: str) -> None:
    print(">>", cmd)
    _, stdout, stderr = client.exec_command(cmd, timeout=60)
    out = stdout.read().decode("utf-8", errors="replace")
    err = stderr.read().decode("utf-8", errors="replace")
    print((out + err)[-3000:])

run("systemctl is-active pok-server; systemctl status pok-server --no-pager | head -20")
run("curl -sS http://127.0.0.1:8080/health; echo")
run("ss -lntp | grep 8080 || netstat -lntp | grep 8080")
run("firewall-cmd --list-ports 2>/dev/null || true")
run("iptables -L INPUT -n | head -30")
client.close()
