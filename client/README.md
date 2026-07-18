# POK 客户端（Flutter）

## 运行

```bash
flutter pub get
flutter run
```

大厅默认服务器 `127.0.0.1:8080`，联机时改为云服务器公网 IP。

## 打 APK

```bash
# 国内网络建议
# export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
# export PUB_HOSTED_URL=https://pub.flutter-io.cn

flutter build apk --release --target-platform android-arm64
```

产物：`build/app/outputs/flutter-apk/app-release.apk`
