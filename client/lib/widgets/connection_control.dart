import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../net/ws_client.dart';

/// 连接与房间同步是两个状态，牌桌只有收到当前快照后才显示在线。
class ConnectionControl extends StatelessWidget {
  const ConnectionControl({
    super.key,
    required this.client,
    this.inRoom = false,
    this.compact = false,
    this.enabled = true,
  });

  final PokClient client;
  final bool inRoom;
  final bool compact;
  final bool enabled;

  bool get _ready => inRoom ? client.roomReady : client.connected;

  Future<void> _connect(BuildContext context) async {
    if (!enabled || client.connecting) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (inRoom && _ready) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('重新连接牌桌？'),
          content: const Text('当前连接正常。重连时行动倒计时会继续，超时会自动过牌或弃牌。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('确认重连')),
          ],
        ),
      );
      if (confirmed != true || !context.mounted || client.connecting) return;
    }
    HapticFeedback.selectionClick();
    await client.manualReconnect();
    if (inRoom || !context.mounted || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content:
            Text(_ready ? '已连接服务器' : client.connectionError ?? '连接失败，请检查网络后重试'),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) {
        final online = _ready;
        final busy = client.connecting;
        final color = busy
            ? const Color(0xFFFFD477)
            : online
                ? const Color(0xFF84E0AC)
                : inRoom || client.connectionError != null
                    ? const Color(0xFFFFAB95)
                    : const Color(0xFFE4C88E);
        final label = busy
            ? '连接中…'
            : inRoom
                ? '重连'
                : online
                    ? '重新连接'
                    : '连接服务器';
        return ValueListenableBuilder<int?>(
          valueListenable: client.latency,
          builder: (context, ms, _) {
            final status = busy
                ? '正在连接'
                : !online
                    ? '未连接'
                    : ms == null
                        ? '已连接'
                        : '$ms ms';
            return Tooltip(
              message: '$status · $label',
              child: TextButton(
                onPressed: !enabled || busy ? null : () => _connect(context),
                style: TextButton.styleFrom(
                  foregroundColor: color,
                  disabledForegroundColor: color.withValues(alpha: 0.8),
                  minimumSize: Size(compact ? 44 : 110, 42),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 10),
                  backgroundColor:
                      compact ? null : color.withValues(alpha: .08),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (busy)
                    SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                            color: color, strokeWidth: 2))
                  else
                    Icon(online ? Icons.wifi_rounded : Icons.sync,
                        size: compact ? 15 : 18),
                  const SizedBox(width: 5),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(label,
                        style: TextStyle(
                            fontSize: compact ? 11 : 13,
                            fontWeight: FontWeight.w700)),
                    if (!busy && online)
                      Text(status,
                          style: TextStyle(fontSize: compact ? 9 : 11)),
                  ]),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}
