import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'virtual_key_map.dart';

/// 一个键位绑定：Win32 虚拟键码 + 修饰键。
///
/// 之所以不直接存 Flutter 的 `LogicalKeyboardKey`，是因为系统级
/// `RegisterHotKey` 只认 VK 码；统一成 VK + 修饰位之后，录制、落盘、
/// 应用内匹配、全局注册四处使用同一套表示。
@immutable
class ShortcutKey {
  const ShortcutKey({
    required this.virtualKey,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.win = false,
  });

  /// 由 Flutter 逻辑键 + 当前修饰键状态构造；键不在映射表内时返回 null。
  static ShortcutKey? fromLogicalKey(
    LogicalKeyboardKey key, {
    bool ctrl = false,
    bool alt = false,
    bool shift = false,
    bool win = false,
  }) {
    final int? virtualKey = VirtualKeyMap.virtualKeyOf(key);
    if (virtualKey == null) {
      return null;
    }
    return ShortcutKey(
      virtualKey: virtualKey,
      ctrl: ctrl,
      alt: alt,
      shift: shift,
      win: win,
    );
  }

  /// 反序列化；结构非法或键码无效时返回 null（视为「未绑定」）。
  static ShortcutKey? fromJson(Object? value) {
    if (value is! Map) {
      return null;
    }
    final Object? rawVirtualKey = value['virtualKey'];
    if (rawVirtualKey is! num) {
      return null;
    }
    final int virtualKey = rawVirtualKey.toInt();
    if (virtualKey <= 0) {
      return null;
    }
    return ShortcutKey(
      virtualKey: virtualKey,
      ctrl: value['ctrl'] == true,
      alt: value['alt'] == true,
      shift: value['shift'] == true,
      win: value['win'] == true,
    );
  }

  /// Win32 虚拟键码。
  final int virtualKey;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool win;

  bool get hasModifier => ctrl || alt || shift || win;

  /// 组合键签名：判重与相等比较都用它（VK 码低位足够，左移 4 位放修饰位）。
  int get signature =>
      (virtualKey << 4) |
      (ctrl ? 1 : 0) |
      (alt ? 2 : 0) |
      (shift ? 4 : 0) |
      (win ? 8 : 0);

  /// 展示文案，如 `Ctrl + Alt + F8`。
  String get label {
    final List<String> parts = <String>[
      if (ctrl) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (win) 'Win',
      VirtualKeyMap.labelOf(virtualKey),
    ];
    return parts.join(' + ');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'virtualKey': virtualKey,
    'ctrl': ctrl,
    'alt': alt,
    'shift': shift,
    'win': win,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ShortcutKey && other.signature == signature);

  @override
  int get hashCode => signature;

  @override
  String toString() => 'ShortcutKey($label)';
}
