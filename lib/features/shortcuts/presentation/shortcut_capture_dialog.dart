import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_palette.dart';
import '../../../theme/app_spacing.dart';
import '../domain/shortcut_key.dart';

/// 录制结果：`key == null` 表示用户主动清除了该绑定。
@immutable
class ShortcutCaptureResult {
  const ShortcutCaptureResult(this.key);

  final ShortcutKey? key;
}

/// 弹出按键录制对话框；用户取消时返回 null。
Future<ShortcutCaptureResult?> captureShortcutKey(
  BuildContext context, {
  required String title,
  required String hint,
  required ShortcutKey? current,
}) {
  return showDialog<ShortcutCaptureResult>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext context) =>
        _CaptureDialog(title: title, hint: hint, current: current),
  );
}

/// 按键录制对话框：捕获一次组合键。
///
/// 交互约定：按下组合键即完成录制；单独按 Esc 取消；不带修饰键的
/// Backspace / Delete 清除该绑定。
class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({
    required this.title,
    required this.hint,
    required this.current,
  });

  final String title;
  final String hint;
  final ShortcutKey? current;

  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
      ),
      title: Text(widget.title, style: theme.textTheme.titleMedium),
      content: Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.lg,
              ),
              decoration: BoxDecoration(
                color: palette.surfaceAlt,
                borderRadius: const BorderRadius.all(
                  Radius.circular(AppRadius.sm),
                ),
                border: Border.all(color: palette.divider),
              ),
              child: Text(
                _pendingLabel(),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.emphasized,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '当前绑定：${widget.current?.label ?? '未设置'}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.hint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }

  /// 已按下的修饰键预览，便于用户确认组合是否正确。
  String _pendingLabel() {
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final List<String> parts = <String>[
      if (keyboard.isControlPressed) 'Ctrl',
      if (keyboard.isAltPressed) 'Alt',
      if (keyboard.isShiftPressed) 'Shift',
      if (keyboard.isMetaPressed) 'Win',
    ];
    if (parts.isEmpty) {
      return '请按下组合键';
    }
    return '${parts.join(' + ')} + …';
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      // 松开修饰键后预览要跟着变，这里不消费事件但需要刷新界面。
      setState(() {});
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.handled;
    }
    final LogicalKeyboardKey logicalKey = event.logicalKey;

    // 只按了修饰键：不算完成，继续等主键。
    if (_isModifierKey(logicalKey)) {
      setState(() {});
      return KeyEventResult.handled;
    }
    if (logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool plain =
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed &&
        !keyboard.isMetaPressed;
    if (plain &&
        (logicalKey == LogicalKeyboardKey.backspace ||
            logicalKey == LogicalKeyboardKey.delete)) {
      Navigator.of(context).pop(const ShortcutCaptureResult(null));
      return KeyEventResult.handled;
    }

    final ShortcutKey? captured = ShortcutKey.fromLogicalKey(
      logicalKey,
      ctrl: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      win: keyboard.isMetaPressed,
    );
    if (captured == null) {
      // 不支持的键（媒体键、输入法键等）：停在对话框里让用户重按。
      setState(() {});
      return KeyEventResult.handled;
    }
    Navigator.of(context).pop(ShortcutCaptureResult(captured));
    return KeyEventResult.handled;
  }

  static bool _isModifierKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.control ||
        key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.shift ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.alt ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.meta ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight;
  }
}
