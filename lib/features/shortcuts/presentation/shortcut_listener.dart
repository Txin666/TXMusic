import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/shortcut_controller.dart';
import '../domain/shortcut_action.dart';
import '../domain/shortcut_key.dart';

/// 应用内快捷键入口：挂在外壳最外层，监听整个应用的键盘事件。
///
/// 为什么用 `HardwareKeyboard.addHandler` 而不是 `Focus(onKeyEvent:)`
/// 或 `CallbackShortcuts`：后两者依赖焦点链，一旦当前页面没有任何可聚焦控件
/// （例如刚启动的列表页），按键就冒泡不到外壳，快捷键会整片失效。
/// `HardwareKeyboard` 的处理器与焦点无关，稳定覆盖所有路由、浮层与空焦点场景。
///
/// 不消费事件本身，因此输入框打字、按钮的空格激活等既有行为完全不受影响；
/// 需要避让的场景（焦点在 `EditableText` 里且按键不带 Ctrl/Alt）在这里直接放行。
class ShortcutListener extends ConsumerStatefulWidget {
  const ShortcutListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShortcutListener> createState() => _ShortcutListenerState();
}

class _ShortcutListenerState extends ConsumerState<ShortcutListener> {
  @override
  void initState() {
    super.initState();
    // 触发控制器初始化：恢复磁盘键位并注册系统全局快捷键。
    ref.read(shortcutsControllerProvider);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  Widget build(BuildContext context) {
    // 不 watch 快捷键状态：处理器每次按键时实时读取，键位改动无需重建整棵子树。
    return widget.child;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    // 长按重复事件不重复触发，避免按着音量键把音量一次拉满。
    if (event is! KeyDownEvent) {
      return false;
    }
    // 正在录制新键位时，按键只交给录制对话框。
    if (ref.read(shortcutsControllerProvider).capturing) {
      return false;
    }

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool ctrl = keyboard.isControlPressed;
    final bool alt = keyboard.isAltPressed;

    // 焦点在输入框里：只放行带 Ctrl / Alt 的组合，字符键与空格保持原样，
    // 不与复制粘贴、全选、光标移动等既有编辑快捷键抢按键。
    if (!ctrl && !alt && _isEditingText()) {
      return false;
    }

    final ShortcutKey? pressed = ShortcutKey.fromLogicalKey(
      event.logicalKey,
      ctrl: ctrl,
      alt: alt,
      shift: keyboard.isShiftPressed,
      win: keyboard.isMetaPressed,
    );
    if (pressed == null) {
      return false;
    }

    final ShortcutAction? action = ref
        .read(shortcutsControllerProvider)
        .config
        .actionForInApp(pressed);
    if (action == null) {
      return false;
    }
    unawaited(ref.read(shortcutsControllerProvider.notifier).run(action));
    return true;
  }
}

/// 当前焦点是否落在文本输入区域（`TextField` / 搜索框 / 可编辑文本）。
bool _isEditingText() {
  final BuildContext? context = FocusManager.instance.primaryFocus?.context;
  if (context == null) {
    return false;
  }
  if (context.widget is EditableText) {
    return true;
  }
  return context.findAncestorWidgetOfExactType<EditableText>() != null;
}
