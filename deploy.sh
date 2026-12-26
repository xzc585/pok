#!/usr/bin/env bash
# CentOS 部署脚本：在项目根目录执行
set -euo pipefail

echo "==> 构建并启动 pok-server"
docker compose up -d --build

echo "==> 等待健康检查"
for i in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:18080/health" >/dev/null 2>&1; then
    echo "OK: 服务已就绪"
    curl -sS "http://127.0.0.1:18080/health"
    echo
    exit 0
  fi
  sleep 1
done

echo "WARN: 健康检查超时，请查看: docker compose logs -f pok-server"
exit 1
