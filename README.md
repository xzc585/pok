# POK 德州扑克联机

Flutter Android 客户端 + Node.js WebSocket 服务端。最多 6 人（含机器人），支持断线重连、积分榜、头像/聊天/道具互动；开房可设起始筹码与加注上限。

## 已构建 APK

安装包已打好，可直接拷到手机安装：

- 根目录：[`pok-release.apk`](pok-release.apk)（约 17MB，arm64）
- 或：`client/build/app/outputs/flutter-apk/app-release.apk`

首次安装需允许「未知来源 / 安装未知应用」。

## 目录

- `server/` — 权威牌局服务（发牌、下注、比牌、机器人）
- `client/` — Flutter App 源码
- `docker-compose.yml` — CentOS 一键部署服务端
- `deploy.sh` — 服务器部署辅助脚本

## 云服务器部署（CentOS + Docker）

联机**需要**你的云服务器：发牌与下注由服务端权威执行。

1. 安装 Docker / Docker Compose（若未安装）
2. 把本仓库上传到服务器，进入项目根目录：

```bash
chmod +x deploy.sh
./deploy.sh
# 或：docker compose up -d --build
```

3. 开放防火墙端口 `8080`（云厂商安全组 + firewalld）

```bash
# firewalld 示例
sudo firewall-cmd --permanent --add-port=8080/tcp
sudo firewall-cmd --reload
```

4. 健康检查：`http://你的公网IP:8080/health`
5. 手机 App 大厅填写服务器：`你的公网IP:8080`

查看日志：

```bash
docker compose logs -f pok-server
```

## 本地跑服务端

需要 Node.js 18+（推荐 20）：

```bash
cd server
npm install
npm run dev
```

联调模拟（需服务已启动）：

```bash
npx tsx src/integration_sim.ts
```

## 重新打 Android APK

### 环境

1. 安装 Flutter SDK
2. 安装 Android SDK（可用 Android Studio 或 cmdline-tools）
3. 国内网络建议设置镜像后再构建：

```powershell
$env:FLUTTER_STORAGE_BASE_URL = "https://storage.flutter-io.cn"
$env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"
```

### 构建

```bash
cd client
flutter pub get
flutter build apk --release --target-platform android-arm64
```

产物：`client/build/app/outputs/flutter-apk/app-release.apk`

## 怎么玩

1. 安装最新 APK（服务器已内置，无需填地址）
2. 房主创建房间，把 6 位房间号发给朋友
3. 其他人填「昵称 + 房间号」加入（昵称房间内唯一，最多 6 人）
4. 断线重连：填同一房间号 + 同一昵称；若原设备仍在线会询问是否顶号
5. 点头像丢道具（有飞行动画和音效）；右上角可开聊天/积分榜
6. 加注可用「1/2底池 / 底池 / 最大」快捷键

## 游戏规则（家规局）

- 起始筹码 1000，盲注 5/10，单次加注上限默认 200
- **全下 / ALL IN** = 推到当次加注上限（非梭光全部筹码；筹码不够才押光）
- **翻前**：中间位只能跟/弃，仅大盲位可加注；想看三张底牌须跟注，有注不能过牌
- **翻牌起**：所有人可加注（更接近标准德州）
- 含边池比牌；局间需全员准备；真人行动超时按可过则过否则弃
- App 内牌桌顶栏「书本」图标可查看完整规则与标准差异说明

## 协议摘要

WebSocket 路径：`ws://host:8080/ws`

客户端：`create_room` / `join_room` / `add_bot` / `remove_bot` / `start_game` / `action`  
服务端：`room_state` / `hand_result` / `error`
