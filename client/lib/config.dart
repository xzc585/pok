/// 固定游戏服务器（大厅不再展示输入框）
const String kDefaultServerHost = '81.69.249.166:8080';

String avatarFullUrl(String? path) {
  if (path == null || path.isEmpty) return '';
  if (path.startsWith('http://') || path.startsWith('https://')) return path;
  final host = kDefaultServerHost.replaceAll(RegExp(r'^https?://'), '');
  return 'http://$host$path';
}
