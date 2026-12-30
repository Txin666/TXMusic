import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/local_store.dart';

/// 应用设置状态。
@immutable
class SettingsState {
  const SettingsState({
    this.themeMode = ThemeMode.dark,
    this.showLyricOnBar = true,
    this.showLyricTranslation = true,
    this.audioQuality = AudioQuality.high,
    this.autoPlayNext = true,
  });

  final ThemeMode themeMode;
  final bool showLyricOnBar;

  /// 播放页歌词区是否在主歌词下方显示译文（KRC `[language:trans]`）。
  final bool showLyricTranslation;

  final AudioQuality audioQuality;
  final bool autoPlayNext;

  SettingsState copyWith({
    ThemeMode? themeMode,
    bool? showLyricOnBar,
    bool? showLyricTranslation,
    AudioQuality? audioQuality,
    bool? autoPlayNext,
  }) {
    return SettingsState(
      themeMode: themeMode ?? this.themeMode,
      showLyricOnBar: showLyricOnBar ?? this.showLyricOnBar,
      showLyricTranslation: showLyricTranslation ?? this.showLyricTranslation,
      audioQuality: audioQuality ?? this.audioQuality,
      autoPlayNext: autoPlayNext ?? this.autoPlayNext,
    );
  }

  /// 落盘用的纯数据（枚举存 `name`，读回时按名字还原）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'themeMode': themeMode.name,
    'showLyricOnBar': showLyricOnBar,
    'showLyricTranslation': showLyricTranslation,
    'audioQuality': audioQuality.name,
    'autoPlayNext': autoPlayNext,
  };
}

/// 音质阶梯（文档 §6 音质降级顺序）。
enum AudioQuality { standard, high, lossless, hifi }

extension AudioQualityX on AudioQuality {
  String get label {
    switch (this) {
      case AudioQuality.standard:
        return '标准 128k';
      case AudioQuality.high:
        return '高品质 320k';
      case AudioQuality.lossless:
        return '无损 FLAC';
      case AudioQuality.hifi:
        return 'Hi-Res';
    }
  }
}

/// 设置编排：主题、播放、音质等。
///
/// 所有设置真实落盘到 [LocalStore] 的 `settings.json`（与收藏 / 播放历史同目录），
/// 启动时异步恢复一次；恢复期间用户已经手动改过的项不会被旧值覆盖。
class SettingsController extends Notifier<SettingsState> {
  static const String storageFileName = 'settings.json';

  /// 恢复完成前用户已改过设置：以内存里的新值为准，丢弃磁盘旧值。
  bool _changedByUser = false;

  @override
  SettingsState build() {
    unawaited(_restore());
    return const SettingsState();
  }

  void setThemeMode(ThemeMode mode) {
    _changedByUser = true;
    state = state.copyWith(themeMode: mode);
    unawaited(_persist());
  }

  void setShowLyricOnBar(bool enabled) {
    _changedByUser = true;
    state = state.copyWith(showLyricOnBar: enabled);
    unawaited(_persist());
  }

  void setShowLyricTranslation(bool enabled) {
    _changedByUser = true;
    state = state.copyWith(showLyricTranslation: enabled);
    unawaited(_persist());
  }

  void setAudioQuality(AudioQuality quality) {
    _changedByUser = true;
    state = state.copyWith(audioQuality: quality);
    unawaited(_persist());
  }

  void setAutoPlayNext(bool enabled) {
    _changedByUser = true;
    state = state.copyWith(autoPlayNext: enabled);
    unawaited(_persist());
  }

  Future<void> _restore() async {
    try {
      final Map<String, dynamic> raw = await LocalStore.readJson(
        storageFileName,
      );
      if (raw.isEmpty || _changedByUser) {
        return;
      }
      state = SettingsState(
        themeMode: _themeModeOf(raw['themeMode']) ?? state.themeMode,
        showLyricOnBar:
            _boolOf(raw['showLyricOnBar']) ?? state.showLyricOnBar,
        showLyricTranslation:
            _boolOf(raw['showLyricTranslation']) ?? state.showLyricTranslation,
        audioQuality:
            _audioQualityOf(raw['audioQuality']) ?? state.audioQuality,
        autoPlayNext: _boolOf(raw['autoPlayNext']) ?? state.autoPlayNext,
      );
    } on Object catch (error) {
      // 读盘失败不影响使用：保持默认值即可。
      debugPrint('恢复设置失败: $error');
    }
  }

  Future<void> _persist() => LocalStore.writeJson(
    storageFileName,
    state.toJson(),
  );

  static bool? _boolOf(Object? value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final String text = value.toLowerCase();
      if (text == 'true') {
        return true;
      }
      if (text == 'false') {
        return false;
      }
    }
    return null;
  }

  static ThemeMode? _themeModeOf(Object? value) {
    final String name = '${value ?? ''}';
    for (final ThemeMode mode in ThemeMode.values) {
      if (mode.name == name) {
        return mode;
      }
    }
    return null;
  }

  static AudioQuality? _audioQualityOf(Object? value) {
    final String name = '${value ?? ''}';
    for (final AudioQuality quality in AudioQuality.values) {
      if (quality.name == name) {
        return quality;
      }
    }
    return null;
  }
}

final settingsControllerProvider =
    NotifierProvider<SettingsController, SettingsState>(SettingsController.new);
