import 'dart:io';

import 'package:flutter/foundation.dart';

/// 用系统默认程序打开链接或本地文件。
///
/// 项目没有引入 `url_launcher`（少一个原生插件、少一处 CMake 注册），
/// 桌面端直接用系统自带命令：
/// - Windows：`rundll32 url.dll,FileProtocolHandler <url>`
/// - macOS：`open <url>`
/// - Linux：`xdg-open <url>`
///
/// 返回 true 表示命令已成功派发（不代表浏览器一定打开了页面）。
Future<bool> openExternalUrl(String url) async {
  final String target = url.trim();
  if (target.isEmpty) {
    return false;
  }
  try {
    final ProcessResult result;
    if (Platform.isWindows) {
      result = await Process.run(
        'rundll32',
        <String>['url.dll,FileProtocolHandler', target],
        runInShell: false,
      );
    } else if (Platform.isMacOS) {
      result = await Process.run('open', <String>[target]);
    } else {
      result = await Process.run('xdg-open', <String>[target]);
    }
    if (result.exitCode != 0) {
      debugPrint('[external] 打开失败(${result.exitCode})：$target');
      return false;
    }
    return true;
  } on Object catch (error) {
    debugPrint('[external] 打开异常：$error');
    return false;
  }
}

/// 启动本地可执行文件（安装包），不等待其退出。
Future<bool> launchLocalFile(String path) async {
  if (path.trim().isEmpty || !File(path).existsSync()) {
    return false;
  }
  try {
    if (Platform.isWindows) {
      await Process.start(
        path,
        const <String>[],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    return await openExternalUrl(path);
  } on Object catch (error) {
    debugPrint('[external] 启动失败：$error');
    return false;
  }
}

/// 打开资源管理器并选中该文件（下载完成后「在文件夹中显示」）。
Future<bool> revealInExplorer(String path) async {
  if (path.trim().isEmpty) {
    return false;
  }
  try {
    if (Platform.isWindows) {
      // explorer.exe 选中文件时经常返回非 0，这里不校验退出码，派发即成功。
      await Process.run('explorer.exe', <String>['/select,', path]);
      return true;
    }
    final File file = File(path);
    return await openExternalUrl(file.parent.path);
  } on Object catch (error) {
    debugPrint('[external] 定位文件失败：$error');
    return false;
  }
}
