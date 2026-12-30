import 'package:flutter/foundation.dart';

/// 一条发布记录：GitHub Release 解析结果，或官网静态 update.json 的等价结构。
///
/// 只保留更新流程真正要用的字段：版本号、说明、安装包地址、发布页地址。
@immutable
class AppRelease {
  const AppRelease({
    required this.version,
    required this.title,
    required this.notes,
    required this.pageUrl,
    this.downloadUrl = '',
    this.downloadName = '',
    this.publishedAt,
    this.sizeBytes = 0,
    this.prerelease = false,
  });

  /// 归一化后的版本号，例如 `3.2.11`（已剥离 `v` 前缀与 `+build`）。
  final String version;

  /// 发布标题，例如「v3.2.11 预览版」。
  final String title;

  /// 更新说明（GitHub Release 正文 / update.json 的 notes）。
  final String notes;

  /// 发布页地址，始终可打开，作为下载失败时的兜底入口。
  final String pageUrl;

  /// 安装包直链；为空表示这条发布没有可下载资产。
  final String downloadUrl;

  /// 安装包文件名，用于落盘命名。
  final String downloadName;

  final DateTime? publishedAt;

  /// 安装包字节数；0 表示未知。
  final int sizeBytes;

  final bool prerelease;

  bool get hasDownload => downloadUrl.isNotEmpty;

  /// 展示用的体积文案，未知时返回空串。
  String get sizeLabel {
    if (sizeBytes <= 0) {
      return '';
    }
    const double kb = 1024;
    if (sizeBytes < kb * kb) {
      return '${(sizeBytes / kb).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / kb / kb).toStringAsFixed(1)} MB';
  }

  /// 更新说明按行拆分，便于 UI 用列表渲染。
  List<String> get noteLines => notes
      .split(RegExp(r'\r?\n'))
      .map((String line) => line.trim())
      .where((String line) => line.isNotEmpty)
      .toList(growable: false);

  @override
  String toString() => 'AppRelease($version)';
}

/// 版本号归一化：`v3.2.11+1` → `3.2.11`。
String normalizeVersion(String raw) {
  String value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final int plus = value.indexOf('+');
  if (plus >= 0) {
    value = value.substring(0, plus);
  }
  final int dash = value.indexOf('-');
  if (dash >= 0) {
    value = value.substring(0, dash);
  }
  return value.trim();
}

int _segmentAt(List<String> segments, int index) {
  if (index >= segments.length) {
    return 0;
  }
  final String raw = segments[index].trim();
  if (raw.isEmpty) {
    return 0;
  }
  // 允许 `3.2.11rc1` 这类尾巴：只取前面的数字部分。
  final RegExpMatch? match = RegExp(r'^\d+').firstMatch(raw);
  if (match == null) {
    return 0;
  }
  return int.tryParse(match.group(0) ?? '') ?? 0;
}

/// 比较两个版本号：`a` 比 `b` 新返回 1，旧返回 -1，相同返回 0。
///
/// 只比较 `x.y.z` 数字部分，`+build` 与 `-pre` 后缀一律忽略。
int compareVersions(String a, String b) {
  final List<String> left = normalizeVersion(a).split('.');
  final List<String> right = normalizeVersion(b).split('.');
  final int length = left.length > right.length ? left.length : right.length;
  for (int i = 0; i < length; i++) {
    final int l = _segmentAt(left, i);
    final int r = _segmentAt(right, i);
    if (l != r) {
      return l > r ? 1 : -1;
    }
  }
  return 0;
}
