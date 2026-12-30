/// 领域实体：歌词行（逐行原文 + 可选译文）。
///
/// 译文来自 KRC 歌词的 `[language:trans]` 段，按起始毫秒与原文行对齐；
/// 老格式 LRC 没有译文，此时 [translation] 保持空串，UI 不额外占位。
class LyricLine {
  const LyricLine(this.time, this.text, {this.translation = ''});

  final Duration time;
  final String text;

  /// 该行译文；无译文为空串（不是 null，避免调用点到处写 `?? ''`）。
  final String translation;

  /// 是否有可用译文（纯空白也算没有）。
  bool get hasTranslation => translation.trim().isNotEmpty;

  LyricLine copyWith({Duration? time, String? text, String? translation}) {
    return LyricLine(
      time ?? this.time,
      text ?? this.text,
      translation: translation ?? this.translation,
    );
  }
}
