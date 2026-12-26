/// 固定游戏服务器（大厅不再展示输入框）
const String kDefaultServerHost = '121.4.17.252:18080';

String avatarFullUrl(String? path) {
  if (path == null || path.isEmpty) return '';
  if (path.startsWith('http://') || path.startsWith('https://')) return path;
  final host = kDefaultServerHost.replaceAll(RegExp(r'^https?://'), '');
  return 'http://$host$path';
}
