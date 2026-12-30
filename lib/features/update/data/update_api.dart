import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../domain/app_release.dart';

/// 更新检查 / 下载过程中的可读错误。
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => 'UpdateException: $message';
}

/// 更新数据源。
///
/// 主源：GitHub Releases API（仓库已公开，无需 token）。
/// 兜底：官网静态 `update.json`（Cloudflare Pages），国内直连 GitHub 失败时用。
class UpdateApi {
  const UpdateApi({this.client});

  /// 可注入的 HTTP 客户端（测试用）；为空时每次请求自建并在结束时释放。
  final http.Client? client;

  static const String owner = 'Txin666';
  static const String repo = 'TXMusic';

  /// 发布页：任何情况下都能打开的人工兜底入口。
  static const String releasesPageUrl =
      'https://github.com/$owner/$repo/releases';

  /// GitHub Releases API（取 10 条，用于跳过草稿 / 预发布）。
  static const String releasesApiUrl =
      'https://api.github.com/repos/$owner/$repo/releases?per_page=10';

  /// 官网静态清单（可选）：内容形如
  /// `{"version":"3.2.12","notes":"- 修复…","downloadUrl":"…","pageUrl":"…"}`。
  static const String siteManifestUrl = 'https://txmusic.pages.dev/update.json';

  static const Duration _timeout = Duration(seconds: 12);

  /// 拉取最新发布；GitHub 不通时自动降级到官网清单。
  Future<AppRelease> fetchLatest() async {
    Object? githubError;
    try {
      return await _fetchFromGithub();
    } on Object catch (error) {
      githubError = error;
      debugPrint('[update] GitHub 取版本失败，尝试官网清单：$error');
    }
    try {
      return await _fetchFromSite();
    } on Object catch (error) {
      throw UpdateException(
        '检查更新失败：${_describe(githubError)} / 官网清单不可用：${_describe(error)}',
      );
    }
  }

  Future<AppRelease> _fetchFromGithub() async {
    final http.Response response = await _get(Uri.parse(releasesApiUrl));
    if (response.statusCode != 200) {
      throw UpdateException('GitHub 返回 HTTP ${response.statusCode}');
    }
    final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) {
      throw const UpdateException('GitHub 返回结构异常');
    }

    final List<Map<String, Object?>> releases = decoded
        .whereType<Map<Object?, Object?>>()
        .map(
          (Map<Object?, Object?> raw) => raw.map<String, Object?>(
            (Object? key, Object? value) => MapEntry<String, Object?>('$key', value),
          ),
        )
        .where((Map<String, Object?> raw) => raw['draft'] != true)
        .toList(growable: false);
    if (releases.isEmpty) {
      throw const UpdateException('仓库还没有正式发布版本');
    }

    // 优先正式版；全是预发布时退回最新的预发布，避免完全查不到。
    final List<Map<String, Object?>> stable = releases
        .where((Map<String, Object?> raw) => raw['prerelease'] != true)
        .toList(growable: false);
    final Map<String, Object?> picked = (stable.isNotEmpty ? stable : releases)
        .reduce((Map<String, Object?> a, Map<String, Object?> b) {
          final String at = '${a['published_at'] ?? a['created_at'] ?? ''}';
          final String bt = '${b['published_at'] ?? b['created_at'] ?? ''}';
          return bt.compareTo(at) > 0 ? b : a;
        });

    final String tag = '${picked['tag_name'] ?? picked['name'] ?? ''}';
    final List<Map<String, Object?>> assets =
        ((picked['assets'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<Object?, Object?>>()
            .map(
              (Map<Object?, Object?> raw) => raw.map<String, Object?>(
                (Object? key, Object? value) =>
                    MapEntry<String, Object?>('$key', value),
              ),
            )
            .toList(growable: false);
    final Map<String, Object?>? asset = _pickWindowsAsset(assets);

    final String pageUrl = '${picked['html_url'] ?? releasesPageUrl}';
    return AppRelease(
      version: normalizeVersion(tag.isEmpty ? '${picked['name'] ?? ''}' : tag),
      title: '${picked['name'] ?? tag}',
      notes: '${picked['body'] ?? ''}',
      pageUrl: pageUrl.isEmpty ? releasesPageUrl : pageUrl,
      downloadUrl: asset == null ? '' : '${asset['browser_download_url'] ?? ''}',
      downloadName: asset == null ? '' : '${asset['name'] ?? ''}',
      publishedAt: DateTime.tryParse(
        '${picked['published_at'] ?? picked['created_at'] ?? ''}',
      )?.toLocal(),
      sizeBytes: asset == null ? 0 : _asInt(asset['size']),
      prerelease: picked['prerelease'] == true,
    );
  }

  Future<AppRelease> _fetchFromSite() async {
    final http.Response response = await _get(Uri.parse(siteManifestUrl));
    if (response.statusCode != 200) {
      throw UpdateException('官网清单 HTTP ${response.statusCode}');
    }
    final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<Object?, Object?>) {
      throw const UpdateException('官网清单结构异常');
    }
    final Map<String, Object?> raw = decoded.map<String, Object?>(
      (Object? key, Object? value) => MapEntry<String, Object?>('$key', value),
    );
    final String downloadUrl = '${raw['downloadUrl'] ?? raw['download_url'] ?? ''}';
    final String pageUrl = '${raw['pageUrl'] ?? raw['page_url'] ?? releasesPageUrl}';
    return AppRelease(
      version: normalizeVersion('${raw['version'] ?? ''}'),
      title: '${raw['title'] ?? raw['version'] ?? ''}',
      notes: '${raw['notes'] ?? raw['body'] ?? ''}',
      pageUrl: pageUrl.isEmpty ? releasesPageUrl : pageUrl,
      downloadUrl: downloadUrl,
      downloadName: '${raw['downloadName'] ?? ''}',
      publishedAt: DateTime.tryParse('${raw['publishedAt'] ?? ''}')?.toLocal(),
      sizeBytes: _asInt(raw['size']),
      prerelease: raw['prerelease'] == true,
    );
  }

  /// 下载安装包到 [target]，按已收字节回调进度；[total] 为 0 表示服务端未给长度。
  Future<void> download(
    AppRelease release,
    File target, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (!release.hasDownload) {
      throw const UpdateException('这条发布没有可下载的安装包');
    }
    final http.Client httpClient = client ?? http.Client();
    final bool ownsClient = client == null;
    IOSink? sink;
    try {
      final http.StreamedResponse response = await httpClient
          .send(
            http.Request('GET', Uri.parse(release.downloadUrl))
              ..headers['User-Agent'] = 'TXMusic-UpdateCheck',
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateException('下载失败（HTTP ${response.statusCode}）');
      }
      final int total = response.contentLength ?? release.sizeBytes;
      if (!target.parent.existsSync()) {
        target.parent.createSync(recursive: true);
      }
      sink = target.openWrite();
      int received = 0;
      await for (final List<int> chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } on UpdateException {
      rethrow;
    } on Object catch (error) {
      throw UpdateException('下载中断：$error');
    } finally {
      await sink?.close();
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  Future<http.Response> _get(Uri uri) {
    final http.Client httpClient = client ?? http.Client();
    final bool ownsClient = client == null;
    return httpClient
        .get(
          uri,
          headers: const <String, String>{
            'User-Agent': 'TXMusic-UpdateCheck',
            'Accept': 'application/vnd.github+json, application/json',
          },
        )
        .timeout(_timeout)
        .whenComplete(() {
          if (ownsClient) {
            httpClient.close();
          }
        });
  }

  /// 安装包挑选优先级：Setup exe > 任意 exe > zip > 第一个资产。
  static Map<String, Object?>? _pickWindowsAsset(
    List<Map<String, Object?>> assets,
  ) {
    if (assets.isEmpty) {
      return null;
    }
    Map<String, Object?>? anyExe;
    Map<String, Object?>? anyZip;
    for (final Map<String, Object?> asset in assets) {
      final String name = '${asset['name'] ?? ''}'.toLowerCase();
      if (!name.endsWith('.exe') && !name.endsWith('.zip')) {
        continue;
      }
      if (name.endsWith('.exe')) {
        if (name.contains('setup') || name.contains('installer')) {
          return asset;
        }
        anyExe ??= asset;
      } else {
        anyZip ??= asset;
      }
    }
    return anyExe ?? anyZip ?? assets.first;
  }

  static int _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse('$value') ?? 0;
  }

  static String _describe(Object? error) {
    if (error == null) {
      return '未知错误';
    }
    if (error is UpdateException) {
      return error.message;
    }
    return '$error';
  }
}
