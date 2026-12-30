import 'package:flutter/services.dart';

/// 一条映射记录：Win32 虚拟键码 + Flutter 逻辑键 + 展示文案。
class _KeyEntry {
  const _KeyEntry(this.virtualKey, this.logicalKey, this.label);

  final int virtualKey;
  final LogicalKeyboardKey logicalKey;
  final String label;
}

/// Win32 虚拟键码（`VK_*`）与 Flutter [LogicalKeyboardKey] 的双向映射。
///
/// 键位统一以 Win32 VK 码落盘：应用内监听把 Flutter 按键换算成 VK，
/// 系统全局快捷键则把同一个 VK 直接交给 `RegisterHotKey`；设置页胶囊按钮上的
/// 文案也由这张表产出。三处共用一份表示，不会出现「录制时是 F8、注册时却变成
/// 别的键」这类偏差。
///
/// 覆盖范围：A-Z、0-9、F1-F24、方向键、空格 / 回车 / Esc / Tab / 退格 /
/// Delete / Insert / Home / End / PageUp / PageDown，以及主键盘区常用标点
/// （`;` `=` `,` `-` `.` `/` `` ` `` `[` `\` `]` `'`）。
class VirtualKeyMap {
  const VirtualKeyMap._();

  // 常用键的 VK 码常量（供默认键位等 const 场景引用）。
  static const int space = 0x20;
  static const int enter = 0x0D;
  static const int escape = 0x1B;
  static const int backspace = 0x08;
  static const int delete = 0x2E;
  static const int left = 0x25;
  static const int up = 0x26;
  static const int right = 0x27;
  static const int down = 0x28;

  /// 默认键位用到的字母 / 功能键。
  static const int keyL = 0x4C;
  static const int keyF8 = 0x77;

  /// 主键盘区标点的 VK 码（OEM 键）。
  static const int semicolon = 0xBA;
  static const int equal = 0xBB;
  static const int comma = 0xBC;
  static const int minus = 0xBD;
  static const int period = 0xBE;
  static const int slash = 0xBF;
  static const int backquote = 0xC0;
  static const int bracketLeft = 0xDB;
  static const int backslash = 0xDC;
  static const int bracketRight = 0xDD;
  static const int quote = 0xDE;

  static const List<_KeyEntry> _entries = <_KeyEntry>[
    // ---- 字母 ----
    _KeyEntry(0x41, LogicalKeyboardKey.keyA, 'A'),
    _KeyEntry(0x42, LogicalKeyboardKey.keyB, 'B'),
    _KeyEntry(0x43, LogicalKeyboardKey.keyC, 'C'),
    _KeyEntry(0x44, LogicalKeyboardKey.keyD, 'D'),
    _KeyEntry(0x45, LogicalKeyboardKey.keyE, 'E'),
    _KeyEntry(0x46, LogicalKeyboardKey.keyF, 'F'),
    _KeyEntry(0x47, LogicalKeyboardKey.keyG, 'G'),
    _KeyEntry(0x48, LogicalKeyboardKey.keyH, 'H'),
    _KeyEntry(0x49, LogicalKeyboardKey.keyI, 'I'),
    _KeyEntry(0x4A, LogicalKeyboardKey.keyJ, 'J'),
    _KeyEntry(0x4B, LogicalKeyboardKey.keyK, 'K'),
    _KeyEntry(0x4C, LogicalKeyboardKey.keyL, 'L'),
    _KeyEntry(0x4D, LogicalKeyboardKey.keyM, 'M'),
    _KeyEntry(0x4E, LogicalKeyboardKey.keyN, 'N'),
    _KeyEntry(0x4F, LogicalKeyboardKey.keyO, 'O'),
    _KeyEntry(0x50, LogicalKeyboardKey.keyP, 'P'),
    _KeyEntry(0x51, LogicalKeyboardKey.keyQ, 'Q'),
    _KeyEntry(0x52, LogicalKeyboardKey.keyR, 'R'),
    _KeyEntry(0x53, LogicalKeyboardKey.keyS, 'S'),
    _KeyEntry(0x54, LogicalKeyboardKey.keyT, 'T'),
    _KeyEntry(0x55, LogicalKeyboardKey.keyU, 'U'),
    _KeyEntry(0x56, LogicalKeyboardKey.keyV, 'V'),
    _KeyEntry(0x57, LogicalKeyboardKey.keyW, 'W'),
    _KeyEntry(0x58, LogicalKeyboardKey.keyX, 'X'),
    _KeyEntry(0x59, LogicalKeyboardKey.keyY, 'Y'),
    _KeyEntry(0x5A, LogicalKeyboardKey.keyZ, 'Z'),
    // ---- 数字（主键盘区）----
    _KeyEntry(0x30, LogicalKeyboardKey.digit0, '0'),
    _KeyEntry(0x31, LogicalKeyboardKey.digit1, '1'),
    _KeyEntry(0x32, LogicalKeyboardKey.digit2, '2'),
    _KeyEntry(0x33, LogicalKeyboardKey.digit3, '3'),
    _KeyEntry(0x34, LogicalKeyboardKey.digit4, '4'),
    _KeyEntry(0x35, LogicalKeyboardKey.digit5, '5'),
    _KeyEntry(0x36, LogicalKeyboardKey.digit6, '6'),
    _KeyEntry(0x37, LogicalKeyboardKey.digit7, '7'),
    _KeyEntry(0x38, LogicalKeyboardKey.digit8, '8'),
    _KeyEntry(0x39, LogicalKeyboardKey.digit9, '9'),
    // ---- 功能键 ----
    _KeyEntry(0x70, LogicalKeyboardKey.f1, 'F1'),
    _KeyEntry(0x71, LogicalKeyboardKey.f2, 'F2'),
    _KeyEntry(0x72, LogicalKeyboardKey.f3, 'F3'),
    _KeyEntry(0x73, LogicalKeyboardKey.f4, 'F4'),
    _KeyEntry(0x74, LogicalKeyboardKey.f5, 'F5'),
    _KeyEntry(0x75, LogicalKeyboardKey.f6, 'F6'),
    _KeyEntry(0x76, LogicalKeyboardKey.f7, 'F7'),
    _KeyEntry(0x77, LogicalKeyboardKey.f8, 'F8'),
    _KeyEntry(0x78, LogicalKeyboardKey.f9, 'F9'),
    _KeyEntry(0x79, LogicalKeyboardKey.f10, 'F10'),
    _KeyEntry(0x7A, LogicalKeyboardKey.f11, 'F11'),
    _KeyEntry(0x7B, LogicalKeyboardKey.f12, 'F12'),
    _KeyEntry(0x7C, LogicalKeyboardKey.f13, 'F13'),
    _KeyEntry(0x7D, LogicalKeyboardKey.f14, 'F14'),
    _KeyEntry(0x7E, LogicalKeyboardKey.f15, 'F15'),
    _KeyEntry(0x7F, LogicalKeyboardKey.f16, 'F16'),
    _KeyEntry(0x80, LogicalKeyboardKey.f17, 'F17'),
    _KeyEntry(0x81, LogicalKeyboardKey.f18, 'F18'),
    _KeyEntry(0x82, LogicalKeyboardKey.f19, 'F19'),
    _KeyEntry(0x83, LogicalKeyboardKey.f20, 'F20'),
    _KeyEntry(0x84, LogicalKeyboardKey.f21, 'F21'),
    _KeyEntry(0x85, LogicalKeyboardKey.f22, 'F22'),
    _KeyEntry(0x86, LogicalKeyboardKey.f23, 'F23'),
    _KeyEntry(0x87, LogicalKeyboardKey.f24, 'F24'),
    // ---- 方向键与小键盘外的编辑键 ----
    _KeyEntry(0x25, LogicalKeyboardKey.arrowLeft, '←'),
    _KeyEntry(0x26, LogicalKeyboardKey.arrowUp, '↑'),
    _KeyEntry(0x27, LogicalKeyboardKey.arrowRight, '→'),
    _KeyEntry(0x28, LogicalKeyboardKey.arrowDown, '↓'),
    _KeyEntry(0x20, LogicalKeyboardKey.space, 'Space'),
    _KeyEntry(0x0D, LogicalKeyboardKey.enter, 'Enter'),
    _KeyEntry(0x1B, LogicalKeyboardKey.escape, 'Esc'),
    _KeyEntry(0x09, LogicalKeyboardKey.tab, 'Tab'),
    _KeyEntry(0x08, LogicalKeyboardKey.backspace, 'Backspace'),
    _KeyEntry(0x2E, LogicalKeyboardKey.delete, 'Delete'),
    _KeyEntry(0x2D, LogicalKeyboardKey.insert, 'Insert'),
    _KeyEntry(0x24, LogicalKeyboardKey.home, 'Home'),
    _KeyEntry(0x23, LogicalKeyboardKey.end, 'End'),
    _KeyEntry(0x21, LogicalKeyboardKey.pageUp, 'PageUp'),
    _KeyEntry(0x22, LogicalKeyboardKey.pageDown, 'PageDown'),
    // ---- 主键盘区标点 ----
    _KeyEntry(0xBA, LogicalKeyboardKey.semicolon, ';'),
    _KeyEntry(0xBB, LogicalKeyboardKey.equal, '='),
    _KeyEntry(0xBC, LogicalKeyboardKey.comma, ','),
    _KeyEntry(0xBD, LogicalKeyboardKey.minus, '-'),
    _KeyEntry(0xBE, LogicalKeyboardKey.period, '.'),
    _KeyEntry(0xBF, LogicalKeyboardKey.slash, '/'),
    _KeyEntry(0xC0, LogicalKeyboardKey.backquote, '`'),
    _KeyEntry(0xDB, LogicalKeyboardKey.bracketLeft, '['),
    _KeyEntry(0xDC, LogicalKeyboardKey.backslash, r'\'),
    _KeyEntry(0xDD, LogicalKeyboardKey.bracketRight, ']'),
    _KeyEntry(0xDE, LogicalKeyboardKey.quote, "'"),
  ];

  static final Map<int, _KeyEntry> _byVirtualKey = <int, _KeyEntry>{
    for (final _KeyEntry entry in _entries) entry.virtualKey: entry,
  };

  static final Map<int, int> _virtualKeyByLogicalId = <int, int>{
    for (final _KeyEntry entry in _entries)
      entry.logicalKey.keyId: entry.virtualKey,
  };

  /// Flutter 逻辑键 → VK 码；不在覆盖范围内返回 null。
  static int? virtualKeyOf(LogicalKeyboardKey key) =>
      _virtualKeyByLogicalId[key.keyId];

  /// VK 码 → 展示文案。
  static String labelOf(int virtualKey) {
    final _KeyEntry? entry = _byVirtualKey[virtualKey];
    if (entry != null) {
      return entry.label;
    }
    return '键码 0x${virtualKey.toRadixString(16).toUpperCase()}';
  }

  /// 是否为可识别的按键（未知键码仍允许注册，但不显示友好文案）。
  static bool isKnown(int virtualKey) => _byVirtualKey.containsKey(virtualKey);
}
