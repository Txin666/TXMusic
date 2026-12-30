/// 可绑定快捷键的动作。
///
/// 「应用内快捷键」与「电脑全局快捷键」两套作用域共用这一份动作集合，
/// 各自持有一份键位映射（见 `ShortcutConfig`）。
enum ShortcutAction {
  togglePlayPause('播放 / 暂停'),
  previousTrack('上一首'),
  nextTrack('下一首'),
  volumeUp('音量 +'),
  volumeDown('音量 -'),
  toggleFavorite('收藏歌曲');

  const ShortcutAction(this.label);

  /// 设置页展示用的中文名称。
  final String label;

  /// 系统全局快捷键的注册 id（`RegisterHotKey` 的 id 参数）。
  ///
  /// 必须大于 0 且在应用内唯一；直接由枚举序号推导，保证重启后仍是同一个 id。
  int get hotkeyId => index + 1;
}
