import '../../../core/storage/local_store.dart';
import '../domain/shortcut_config.dart';

/// 快捷键配置落盘：`.local/shortcuts.json`（与收藏 / 设置同目录）。
///
/// 只存键位，不存平台能力；换机器或升级后仍能直接复用。
class ShortcutStore {
  const ShortcutStore._();

  static const String fileName = 'shortcuts.json';

  /// 读取磁盘配置；文件不存在或内容损坏时返回 null（调用方用默认键位）。
  static Future<ShortcutConfig?> load() async {
    final Map<String, dynamic> raw = await LocalStore.readJson(fileName);
    if (raw.isEmpty) {
      return null;
    }
    return ShortcutConfig.fromJson(raw);
  }

  /// 写入磁盘（原子覆盖，失败只记日志，不打断用户操作）。
  static Future<void> save(ShortcutConfig config) =>
      LocalStore.writeJson(fileName, config.toJson());
}
