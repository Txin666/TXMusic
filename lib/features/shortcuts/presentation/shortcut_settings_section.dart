import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop_host.dart';
import '../../../shared/widgets/app_snack_bar.dart';
import '../../../theme/app_palette.dart';
import '../../../theme/app_spacing.dart';
import '../application/shortcut_controller.dart';
import '../domain/shortcut_action.dart';
import '../domain/shortcut_key.dart';
import 'shortcut_capture_dialog.dart';

/// 设置页「快捷键」区块：功能 / 应用内快捷键 / 电脑全局快捷键 三列。
///
/// 每个格子都是可点击的胶囊按钮，点开录制对话框；同一作用域内重复绑定会被
/// 拦截并提示，系统侧注册失败的全局键位会在区块底部列出来。
class ShortcutSettingsSection extends ConsumerWidget {
  const ShortcutSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ShortcutsState state = ref.watch(shortcutsControllerProvider);
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);

    // 与设置页其它区块（_SettingSection）一致的外框与间距。
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: palette.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '快捷键',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: palette.emphasized,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _reset(context, ref),
                    child: const Text('恢复默认'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '应用内快捷键仅在 TX Music 窗口内生效；电脑全局快捷键在系统任意界面都会触发，'
              '清空后即不再注册。点击键位可重新录制，Esc 取消、Backspace 清除。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _HeaderRow(palette: palette, theme: theme),
            Divider(height: AppSpacing.md, color: palette.divider),
            for (final ShortcutAction action in ShortcutAction.values)
              _ShortcutRow(
                action: action,
                inAppKey: state.config.inAppOf(action),
                globalKey: state.config.globalOf(action),
                globalFailed: state.failedGlobal.contains(action),
                onEditInApp: () => _edit(context, ref, action, global: false),
                onEditGlobal: () => _edit(context, ref, action, global: true),
              ),
            if (state.failedGlobal.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: palette.surfaceAlt,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: palette.divider),
                ),
                child: Text(
                  '以下电脑全局快捷键未能注册（可能已被其它程序占用），请换一个组合键：'
                  '${state.failedGlobal.map((ShortcutAction a) => a.label).join('、')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
            if (!DesktopHost.isSupported) ...<Widget>[
              const SizedBox(height: AppSpacing.sm),
              Text(
                '当前平台不支持电脑全局快捷键注册，相关设置只保存在本地。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    ShortcutAction action, {
    required bool global,
  }) async {
    final ShortcutsController controller = ref.read(
      shortcutsControllerProvider.notifier,
    );
    final ShortcutKey? current = global
        ? ref.read(shortcutsControllerProvider).config.globalOf(action)
        : ref.read(shortcutsControllerProvider).config.inAppOf(action);

    // 录制期间挂起应用内监听，否则按下键位的同时就会触发一次该动作。
    ShortcutCaptureResult? result;
    controller.setCapturing(true);
    try {
      result = await captureShortcutKey(
        context,
        title: global ? '录制电脑全局快捷键' : '录制应用内快捷键',
        hint: global
            ? '建议使用 Ctrl / Alt / Shift / Win 的组合，避免与系统快捷键冲突。'
            : '不带修饰键的字母、数字与空格会被输入框优先使用。',
        current: current,
      );
    } finally {
      controller.setCapturing(false);
    }
    if (result == null || !context.mounted) {
      return;
    }
    final ShortcutKey? key = result.key;
    if (key != null) {
      final ShortcutAction? conflict = controller.conflictFor(
        global: global,
        key: key,
        exclude: action,
      );
      if (conflict != null) {
        showAppSnackBar(
          context,
          '${key.label} 已被「${conflict.label}」占用，请换一个组合键',
          kind: AppSnackKind.warning,
        );
        return;
      }
      if (!global && !key.hasModifier) {
        showAppSnackBar(
          context,
          '${key.label} 未带修饰键，在输入框内不会被触发',
          kind: AppSnackKind.info,
        );
      }
    }

    if (global) {
      await controller.setGlobal(action, key);
    } else {
      await controller.setInApp(action, key);
    }
    if (!context.mounted) {
      return;
    }
    showAppSnackBar(
      context,
      key == null
          ? '已清除「${action.label}」的绑定'
          : '「${action.label}」已绑定 ${key.label}',
      kind: AppSnackKind.success,
    );
  }

  Future<void> _reset(BuildContext context, WidgetRef ref) async {
    await ref.read(shortcutsControllerProvider.notifier).resetToDefaults();
    if (!context.mounted) {
      return;
    }
    showAppSnackBar(context, '已恢复默认快捷键', kind: AppSnackKind.success);
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.palette, required this.theme});

  final AppPalette palette;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final TextStyle? style = theme.textTheme.labelMedium?.copyWith(
      color: palette.textSecondary,
    );
    return Row(
      children: <Widget>[
        Expanded(flex: 3, child: Text('功能', style: style)),
        Expanded(flex: 4, child: Text('应用内快捷键', style: style)),
        Expanded(flex: 4, child: Text('电脑全局快捷键', style: style)),
      ],
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.action,
    required this.inAppKey,
    required this.globalKey,
    required this.globalFailed,
    required this.onEditInApp,
    required this.onEditGlobal,
  });

  final ShortcutAction action;
  final ShortcutKey? inAppKey;
  final ShortcutKey? globalKey;
  final bool globalFailed;
  final VoidCallback onEditInApp;
  final VoidCallback onEditGlobal;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Text(
              action.label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.textPrimary,
              ),
            ),
          ),
          Expanded(
            flex: 4,
            child: Align(
              alignment: Alignment.centerLeft,
              child: _KeyChip(
                text: inAppKey?.label ?? '未设置',
                empty: inAppKey == null,
                onPressed: onEditInApp,
              ),
            ),
          ),
          Expanded(
            flex: 4,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _KeyChip(
                    text: globalKey?.label ?? '未设置',
                    empty: globalKey == null,
                    onPressed: onEditGlobal,
                  ),
                  if (globalFailed) ...<Widget>[
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      Icons.error_outline,
                      size: 16,
                      color: theme.colorScheme.error,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 键位胶囊按钮。
class _KeyChip extends StatelessWidget {
  const _KeyChip({
    required this.text,
    required this.empty,
    required this.onPressed,
  });

  final String text;
  final bool empty;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);
    return Material(
      color: palette.surfaceAlt,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: palette.divider),
          ),
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: empty ? palette.textDisabled : palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
