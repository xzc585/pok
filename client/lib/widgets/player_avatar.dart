import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import '../models/game_models.dart';

class PlayerAvatar extends StatelessWidget {
  final int avatarId;
  final String? avatarUrl;
  /// 本机自定义头像路径（持久化预览）
  final String? localPath;
  final double size;
  final bool offline;
  /// null=不显示麦克风角标；true=开麦；false=闭麦
  final bool? micOn;
  final VoidCallback? onTap;

  const PlayerAvatar({
    super.key,
    required this.avatarId,
    this.avatarUrl,
    this.localPath,
    this.size = 40,
    this.offline = false,
    this.micOn,
    this.onTap,
  });

  static const _icons = <IconData>[
    Icons.pets,
    Icons.sports_esports,
    Icons.local_florist,
    Icons.nightlight_round,
    Icons.whatshot,
    Icons.anchor,
    Icons.music_note,
    Icons.terrain,
    Icons.sailing,
    Icons.coffee,
    Icons.bolt,
    Icons.favorite,
  ];

  @override
  Widget build(BuildContext context) {
    final id = avatarId.clamp(0, avatarColors.length - 1);
    final color = Color(avatarColors[id].value);
    final url = avatarFullUrl(avatarUrl);
    final local = localPath;
    final hasLocal = local != null && local.isNotEmpty;
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    final fallback = Icon(
      _icons[id % _icons.length],
      color: Colors.white,
      size: size * 0.5,
    );
    Widget face;
    if (hasLocal) {
      face = Image.file(
        File(local),
        cacheWidth: pixels,
        fit: BoxFit.cover,
        width: size,
        height: size,
        errorBuilder: (_, __, ___) => Center(child: fallback),
      );
    } else if (url.isNotEmpty) {
      face = Image.network(
        url,
        cacheWidth: pixels,
        fit: BoxFit.cover,
        width: size,
        height: size,
        errorBuilder: (_, __, ___) => Center(child: fallback),
      );
    } else {
      face = Center(child: fallback);
    }
    final child = Opacity(
      opacity: offline ? 0.45 : 1,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(color: const Color(0xFFC9A227), width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: face,
      ),
    );
    Widget body = child;
    if (micOn != null) {
      body = Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: size * 0.42,
              height: size * 0.42,
              decoration: BoxDecoration(
                color: micOn!
                    ? const Color(0xFF2E7D32)
                    : const Color(0xFF424242),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF0D1A14), width: 1),
              ),
              child: Icon(
                micOn! ? Icons.mic : Icons.mic_off,
                size: size * 0.28,
                color: Colors.white,
              ),
            ),
          ),
        ],
      );
    }
    if (onTap == null) return body;
    return GestureDetector(onTap: onTap, child: body);
  }
}

Future<int?> showAvatarPicker(
  BuildContext context,
  int current, {
  Future<void> Function(String base64, String mime)? onUpload,
}) {
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: const Color(0xFF1A2E24),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '选择头像',
              style: TextStyle(
                color: Color(0xFFC9A227),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            if (onUpload != null) ...[
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final ok = await pickAndCompressAvatar(onUpload);
                    if (ctx.mounted && ok) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.photo_library),
                  label: const Text('从相册上传（自动压缩）'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFC9A227),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await pickAndCompressAvatar(
                      onUpload,
                      camera: true,
                    );
                    if (ctx.mounted && ok) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.photo_camera, color: Color(0xFFE8D5A3)),
                  label: const Text('拍照上传',
                      style: TextStyle(color: Color(0xFFE8D5A3))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFC9A227)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('或使用默认头像',
                    style: TextStyle(color: Color(0xFF9BB59A), fontSize: 12)),
              ),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < avatarColors.length; i++)
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx, i),
                    child: Stack(
                      children: [
                        PlayerAvatar(avatarId: i, size: 52),
                        if (i == current)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              decoration: const BoxDecoration(
                                color: Color(0xFFC9A227),
                                shape: BoxShape.circle,
                              ),
                              padding: const EdgeInsets.all(2),
                              child: const Icon(Icons.check,
                                  size: 12, color: Colors.black),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

Future<bool> pickAndCompressAvatar(
  Future<void> Function(String base64, String mime) onUpload, {
  bool camera = false,
}) async {
  try {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (file == null) return false;

    final tmp = await getTemporaryDirectory();
    final outPath = p.join(
      tmp.path,
      'avatar_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    final compressed = await FlutterImageCompress.compressAndGetFile(
      file.path,
      outPath,
      quality: 70,
      minWidth: 256,
      minHeight: 256,
      format: CompressFormat.jpeg,
    );
    final path = compressed?.path ?? file.path;
    final bytes = await File(path).readAsBytes();
    if (bytes.length > 120000) {
      // 再压一档
      final out2 = p.join(tmp.path, 'avatar2_${DateTime.now().millisecondsSinceEpoch}.jpg');
      final c2 = await FlutterImageCompress.compressAndGetFile(
        path,
        out2,
        quality: 50,
        minWidth: 192,
        minHeight: 192,
      );
      final b2 = await File(c2?.path ?? path).readAsBytes();
      await onUpload(base64Encode(b2), 'image/jpeg');
      return true;
    }
    await onUpload(base64Encode(bytes), 'image/jpeg');
    return true;
  } catch (e) {
    debugPrint('avatar upload fail: $e');
    return false;
  }
}
