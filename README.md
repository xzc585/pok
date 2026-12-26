# POK 德州扑克联机

Flutter Android 客户端和 HTML 网页版共用 Node.js WebSocket 服务端。每桌最多 6 人（含机器人），支持断线重连、积分榜、聊天和道具互动。

## 开桌和复盘

- 开房默认自由局。10 手定局的盲注固定，20 手升盲每 5 手调整一次，大盲依次为初始值的 1、2、3、4 倍，最高不超过加注上限和 5000。打满手数后表决，继续时保留筹码，下一轮从初始盲注开始。
- 房主可以随机添加机器人，也能按打法挑对手。资本家稳中求进，土豪偏爱大额加注，庄家攻守均衡，投资人慎选起手牌，大亨更常诈唬。
- 打开「牌局回顾」，选「逐步复盘」可按轮次和动作查看公共牌、下注、退回和底池变化。结算摘要合计每人分得的筹码，明细按主池、边池分别列出。分得金额包含本人投入，不等于净赢。
- 本机仅保留本桌最近 20 手的记录，离桌清空。回顾不保存对手底牌，观战不计入个人战绩。只要分得底池就算胜出，平分也计入。跨局、漏手或观战会中断连胜。旧版服务端没有动作记录或单手超过 512 个动作时，只展示结算摘要。

## Android 安装包

在大厅点「检查更新」可获取最新 ARM64 安装包。发布时，`server/public/version.json` 中的版本号、包大小和 SHA-256 要与 `server/public/app/pok-release.apk` 一致。APK 不提交到仓库。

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

3. 默认对外端口为 `18080`，容器内为 `8080`。网页入口为 `http://你的公网IP:18080/` 和 `/pok.html`，健康检查使用 `/health`。
4. Android 连接地址在 `client/lib/config.dart` 中配置。重启服务会清空内存中的牌局，发布前先确认没有在线房间。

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

## 同步 HTML 网页版

页面结构在 `server/public/index.html`。修改页面结构、独立 JS / CSS 或服务端牌型判断代码后，在 `server` 目录运行以下命令，提交生成的两份 HTML。网页打包会复用服务端的牌型判断函数。

```bash
npm run web
npm run check:web
```

`check:web` 检查两个入口与源文件是否一致，并测试免费过牌预选、加注确认、逐步复盘、暗牌隔离和战绩统计。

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

1. 在 Android 或浏览器大厅填写昵称。房主选择快节奏、经典、深筹码或自定义，建好房间后把 6 位房号发给朋友。
2. 朋友输入房号选择加入或观战。同昵称优先回座，观战可用新昵称。掉线后可以点顶部重连，原行动倒计时继续。
3. 点对方头像送道具或喊话。积分榜可只看真人并保留总榜名次。净分等于已带走筹码加当前筹码，再减累计带入。
4. 牌局回顾保留本次在桌期间收到的最近 20 手结算。网页右上角时钟按钮还可切换牌型提示和本桌自动准备，自动准备默认关闭。

## 游戏规则

- 经典桌起始筹码 1000，盲注 5/10。每轮全桌共用加注额度，默认 200。翻前默认仅大盲可加注，房主可选「全员可加」。翻牌后所有可行动玩家都能按剩余额度加注。
- 加注至某个数值表示本轮累计投入。半池、满池以跟齐后的底池计算。封顶表示用完本轮额度，全下表示用完本人剩余筹码。只剩一人能行动且无需跟注时直接发完公共牌并结算。
- 「能过则过」只对本轮下一次免费过牌生效。遇加注、换轮、切后台或断线会取消。服务端在行动超时后能过则过，否则弃牌。
- 每次补筹为本桌起始筹码的一半，向下取整。真人筹码归零后可表决继续或开新一局。开新一局恢复初始筹码、重置手号和补筹次数，保留本桌累计净分。

## 协议摘要

WebSocket 使用 `/ws`。发送 `create_room` 时可传 `allowPreflopRaise: true` 开启翻前全员加注。缺省为仅大盲。客户端可在 `room_list` 每项和 `room_state.settings` 查看该字段，实际操作以 `legalActions` 为准。
