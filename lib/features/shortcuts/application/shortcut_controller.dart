import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/global_hotkeys.dart';
import '../../../core/network/kugou_client.dart';
import '../../library/application/library_providers.dart';
import '../../player/application/player_controller.dart';
import '../../song/domain/song.dart';
import '../data/shortcut_store.dart';
import '../domain/shortcut_action.dart';
import '../domain/shortcut_config.dart';
import '../domain/shortcut_key.dart';

/// 快捷键状态：两套作用域的键位、全局注册失败的动作、是否已从磁盘恢复。
@immutable
class ShortcutsState {
  const ShortcutsState({
    required this.config,
    this.failedGlobal = const <ShortcutAction>{},
    this.restored = false,
    this.capturing = false,
  });

  final ShortcutConfig config;

  /// 系统侧注册失败的全局键位（被其它程序占用等），设置页据此提示。
  final Set<ShortcutAction> failedGlobal;

  /// 是否已完成磁盘恢复（首帧用默认键位渲染，恢复后覆盖）。
  final bool restored;

  /// 是否正在录制新键位；录制期间应用内监听不派发动作，避免录一次就触发一次。
  final bool capturing;

  ShortcutsState copyWith({
    ShortcutConfig? config,
    Set<ShortcutAction>? failedGlobal,
    bool? restored,
    bool? capturing,
  }) {
    return ShortcutsState(
      config: config ?? this.config,
      failedGlobal: failedGlobal ?? this.failedGlobal,
      restored: restored ?? this.restored,
      capturing: capturing ?? this.capturing,
    );
  }
}

/// 快捷键控制器：负责持久化、系统全局注册与应用内动作派发。
class ShortcutsController extends Notifier<ShortcutsState> {
  /// 音量步进：一次 ±5%，与托盘面板保持一致的手感。
  static const double _volumeStep = 0.05;

  /// 用户在恢复完成前就改过键位时，不能被磁盘内容覆盖。
  bool _changedByUser = false;

  @override
  ShortcutsState build() {
    unawaited(_restore());
    return ShortcutsState(config: ShortcutConfig.defaults());
  }

  /// 标记是否处于键位录制状态。
  void setCapturing(bool value) {
    if (state.capturing == value) {
      return;
    }
    state = state.copyWith(capturing: value);
  }

  /// 同作用域冲突检查：返回已占用该键位的动作。
  ShortcutAction? conflictFor({
    required bool global,
    required ShortcutKey key,
    ShortcutAction? exclude,
  }) {
    return global
        ? state.config.conflictingGlobal(key, exclude: exclude)
        : state.config.conflictingInApp(key, exclude: exclude);
  }

  /// 修改某个动作的应用内键位（`null` = 清除）。
  Future<void> setInApp(ShortcutAction action, ShortcutKey? key) async {
    _changedByUser = true;
    state = state.copyWith(config: state.config.withInApp(action, key));
    await ShortcutStore.save(state.config);
  }

  /// 修改某个动作的全局键位（`null` = 不注册），改完立即重注册。
  Future<void> setGlobal(ShortcutAction action, ShortcutKey? key) async {
    _changedByUser = true;
    state = state.copyWith(config: state.config.withGlobal(action, key));
    await ShortcutStore.save(state.config);
    await _applyGlobalBindings();
  }

  /// 恢复产品默认键位，并立即重注册全局热键。
  Future<void> resetToDefaults() async {
    _changedByUser = true;
    state = state.copyWith(config: ShortcutConfig.defaults());
    await ShortcutStore.save(state.config);
    await _applyGlobalBindings();
  }

  /// 执行动作：应用内监听与系统全局回调共用这一条路径。
  Future<void> run(ShortcutAction action) async {
    final PlayerController player = ref.read(playerControllerProvider.notifier);
    switch (action) {
      case ShortcutAction.togglePlayPause:
        player.togglePlayPause();
      case ShortcutAction.previousTrack:
        player.skipPrevious();
      case ShortcutAction.nextTrack:
        player.skipNext();
      case ShortcutAction.volumeUp:
        player.nudgeVolume(_volumeStep);
      case ShortcutAction.volumeDown:
        player.nudgeVolume(-_volumeStep);
      case ShortcutAction.toggleFavorite:
        await _toggleFavorite();
    }
  }

  Future<void> _toggleFavorite() async {
    final Song? song = ref.read(playerControllerProvider).currentSong;
    if (song == null) {
      return;
    }
    try {
      await ref.read(libraryProvider.notifier).toggleFavorite(song);
    } on KugouApiException catch (error) {
      debugPrint('[shortcut] 收藏失败：${error.message}');
    } on Object catch (error) {
      debugPrint('[shortcut] 收藏失败：$error');
    }
  }

  Future<void> _restore() async {
    ShortcutConfig? stored;
    try {
      stored = await ShortcutStore.load();
    } on Object catch (error) {
      debugPrint('[shortcut] 读取本地快捷键失败：$error');
    }
    if (stored != null && !_changedByUser) {
      state = state.copyWith(config: stored);
    }
    state = state.copyWith(restored: true);
    await _applyGlobalBindings();
  }

  /// 全量重注册：先注销全部，再按当前配置逐条注册。
  ///
  /// 全量而不是增量，是为了让「改键位 / 恢复默认 / 清空绑定」都走同一条路径，
  /// 不会残留旧组合键；原生侧注册同一个 id 也是幂等的（先 `UnregisterHotKey`）。
  Future<void> _applyGlobalBindings() async {
    await GlobalHotkeys.initialize(onTrigger: _handleGlobalTrigger);
    await GlobalHotkeys.unregisterAll();
    final Set<ShortcutAction> failed = <ShortcutAction>{};
    for (final ShortcutAction action in ShortcutAction.values) {
      final ShortcutKey? key = state.config.globalOf(action);
      if (key == null) {
        continue;
      }
      final bool registered = await GlobalHotkeys.register(
        id: action.hotkeyId,
        virtualKey: key.virtualKey,
        ctrl: key.ctrl,
        alt: key.alt,
        shift: key.shift,
        win: key.win,
      );
      if (!registered) {
        failed.add(action);
        debugPrint('[shortcut] 全局快捷键注册失败：${action.label} ${key.label}');
      }
    }
    state = state.copyWith(failedGlobal: failed);
  }

  void _handleGlobalTrigger(int id) {
    for (final ShortcutAction action in ShortcutAction.values) {
      if (action.hotkeyId == id) {
        unawaited(run(action));
        return;
      }
    }
  }
}

final NotifierProvider<ShortcutsController, ShortcutsState>
shortcutsControllerProvider =
    NotifierProvider<ShortcutsController, ShortcutsState>(
      ShortcutsController.new,
    );
