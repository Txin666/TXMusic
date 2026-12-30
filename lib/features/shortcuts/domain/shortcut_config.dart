import 'package:flutter/foundation.dart';

import 'shortcut_action.dart';
import 'shortcut_key.dart';
import 'virtual_key_map.dart';

/// 默认「应用内快捷键」：与产品设计稿一致（`null` 表示不绑定）。
const Map<ShortcutAction, ShortcutKey?> kDefaultInAppShortcuts =
    <ShortcutAction, ShortcutKey?>{
      ShortcutAction.togglePlayPause: ShortcutKey(
        virtualKey: VirtualKeyMap.space,
      ),
      ShortcutAction.previousTrack: ShortcutKey(
        virtualKey: VirtualKeyMap.left,
        ctrl: true,
      ),
      ShortcutAction.nextTrack: ShortcutKey(
        virtualKey: VirtualKeyMap.right,
        ctrl: true,
      ),
      ShortcutAction.volumeUp: ShortcutKey(
        virtualKey: VirtualKeyMap.up,
        ctrl: true,
      ),
      ShortcutAction.volumeDown: ShortcutKey(
        virtualKey: VirtualKeyMap.down,
        ctrl: true,
      ),
      ShortcutAction.toggleFavorite: ShortcutKey(
        virtualKey: VirtualKeyMap.keyL,
        ctrl: true,
      ),
    };

/// 默认「电脑全局快捷键」：统一 Ctrl+Alt 前缀，避开系统与浏览器常用组合。
const Map<ShortcutAction, ShortcutKey?> kDefaultGlobalShortcuts =
    <ShortcutAction, ShortcutKey?>{
      ShortcutAction.togglePlayPause: ShortcutKey(
        virtualKey: VirtualKeyMap.keyF8,
        ctrl: true,
        alt: true,
      ),
      ShortcutAction.previousTrack: ShortcutKey(
        virtualKey: VirtualKeyMap.left,
        ctrl: true,
        alt: true,
      ),
      ShortcutAction.nextTrack: ShortcutKey(
        virtualKey: VirtualKeyMap.right,
        ctrl: true,
        alt: true,
      ),
      ShortcutAction.volumeUp: ShortcutKey(
        virtualKey: VirtualKeyMap.up,
        ctrl: true,
        alt: true,
      ),
      ShortcutAction.volumeDown: ShortcutKey(
        virtualKey: VirtualKeyMap.down,
        ctrl: true,
        alt: true,
      ),
      ShortcutAction.toggleFavorite: ShortcutKey(
        virtualKey: VirtualKeyMap.keyL,
        ctrl: true,
        alt: true,
      ),
    };

/// 一次快捷键配置：两套作用域各持一份「动作 → 键位」映射。
///
/// 映射覆盖 [ShortcutAction] 的全部动作，值为 `null` 表示该动作在当前作用域
/// 未绑定（全局作用域下即「不注册这个系统热键」）。
@immutable
class ShortcutConfig {
  ShortcutConfig({
    required Map<ShortcutAction, ShortcutKey?> inApp,
    required Map<ShortcutAction, ShortcutKey?> global,
  }) : inApp = Map<ShortcutAction, ShortcutKey?>.unmodifiable(inApp),
       global = Map<ShortcutAction, ShortcutKey?>.unmodifiable(global);

  /// 产品默认键位。
  factory ShortcutConfig.defaults() => ShortcutConfig(
    inApp: kDefaultInAppShortcuts,
    global: kDefaultGlobalShortcuts,
  );

  /// 从磁盘 JSON 还原；缺失或损坏的动作回退到默认键位。
  factory ShortcutConfig.fromJson(Map<String, dynamic> raw) {
    return ShortcutConfig(
      inApp: _parseScope(raw['inApp'], kDefaultInAppShortcuts),
      global: _parseScope(raw['global'], kDefaultGlobalShortcuts),
    );
  }

  final Map<ShortcutAction, ShortcutKey?> inApp;
  final Map<ShortcutAction, ShortcutKey?> global;

  ShortcutKey? inAppOf(ShortcutAction action) => inApp[action];

  ShortcutKey? globalOf(ShortcutAction action) => global[action];

  /// 应用内键位 → 动作（窗口内按键匹配）。
  ShortcutAction? actionForInApp(ShortcutKey key) =>
      conflictingInApp(key, exclude: null);

  /// 同一作用域内是否已有动作占用了该键位。
  ShortcutAction? conflictingInApp(
    ShortcutKey key, {
    ShortcutAction? exclude,
  }) => _find(inApp, key, exclude);

  ShortcutAction? conflictingGlobal(
    ShortcutKey key, {
    ShortcutAction? exclude,
  }) => _find(global, key, exclude);

  /// 替换某个动作的应用内键位（`null` = 清除）。
  ShortcutConfig withInApp(ShortcutAction action, ShortcutKey? key) {
    return ShortcutConfig(
      inApp: <ShortcutAction, ShortcutKey?>{...inApp, action: key},
      global: global,
    );
  }

  /// 替换某个动作的全局键位（`null` = 不注册）。
  ShortcutConfig withGlobal(ShortcutAction action, ShortcutKey? key) {
    return ShortcutConfig(
      inApp: inApp,
      global: <ShortcutAction, ShortcutKey?>{...global, action: key},
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'inApp': <String, dynamic>{
      for (final ShortcutAction action in ShortcutAction.values)
        action.name: inApp[action]?.toJson(),
    },
    'global': <String, dynamic>{
      for (final ShortcutAction action in ShortcutAction.values)
        action.name: global[action]?.toJson(),
    },
  };

  static ShortcutAction? _find(
    Map<ShortcutAction, ShortcutKey?> bindings,
    ShortcutKey key,
    ShortcutAction? exclude,
  ) {
    for (final ShortcutAction action in ShortcutAction.values) {
      if (action == exclude) {
        continue;
      }
      if (bindings[action] == key) {
        return action;
      }
    }
    return null;
  }

  static Map<ShortcutAction, ShortcutKey?> _parseScope(
    Object? raw,
    Map<ShortcutAction, ShortcutKey?> fallback,
  ) {
    final Map<ShortcutAction, ShortcutKey?> parsed =
        Map<ShortcutAction, ShortcutKey?>.of(fallback);
    if (raw is! Map) {
      return parsed;
    }
    for (final ShortcutAction action in ShortcutAction.values) {
      if (!raw.containsKey(action.name)) {
        continue;
      }
      parsed[action] = ShortcutKey.fromJson(raw[action.name]);
    }
    return parsed;
  }
}
