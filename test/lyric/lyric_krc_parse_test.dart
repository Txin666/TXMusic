import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:txmusic/features/lyric/data/kugou_lyric_api.dart';
import 'package:txmusic/features/lyric/domain/lyric_line.dart';

/// 构造酷狗当前实际返回的 `[language:<base64>]` 段：
/// 正文是 `{"content":[{"type":1,"lyricContent":[["逐行译文"]]}]}`。
String _languageSegment(List<List<String>> rows, {int type = 1}) {
  final Map<String, Object?> json = <String, Object?>{
    'version': 1,
    'content': <Object?>[
      <String, Object?>{
        'language': 0,
        'type': type,
        'lyricContent': rows,
      },
    ],
  };
  return '[language:${base64Encode(utf8.encode(jsonEncode(json)))}]';
}

/// 构造一段明文 KRC：`[startMs,durMs]<offset,dur,flag>字…`。
String _krc({
  required List<String> lyric,
  List<String> trans = const <String>[],
  List<String>? romaLrc,
}) {
  final StringBuffer buffer = StringBuffer()
    ..writeln('[id:\$00000000]')
    ..writeln('[ti:测试歌曲]')
    ..writeln('[ar:测试歌手]')
    ..writeln('[language:lyric]');
  for (final String line in lyric) {
    buffer.writeln(line);
  }
  if (trans.isNotEmpty) {
    buffer.writeln('[language:trans]');
    for (final String line in trans) {
      buffer.writeln(line);
    }
  }
  if (romaLrc != null) {
    buffer.writeln('[language:romalrc]');
    for (final String line in romaLrc) {
      buffer.writeln(line);
    }
  }
  return buffer.toString();
}

/// 把字级标签去掉，方便断言「整行文本」。
List<String> _texts(LyricDocument document) =>
    document.lines.map((LyricLine line) => line.text).toList();

List<String> _translations(LyricDocument document) =>
    document.lines.map((LyricLine line) => line.translation).toList();

void main() {
  group('LyricLine 译文域模型', () {
    test('默认译文为空串，保持 const 构造兼容', () {
      const LyricLine line = LyricLine(
        Duration(milliseconds: 1000),
        '原文',
      );
      expect(line.translation, '');
      expect(line.hasTranslation, isFalse);
    });

    test('纯空白的译文不算有译文', () {
      const LyricLine line = LyricLine(Duration.zero, '原文', translation: '  ');
      expect(line.hasTranslation, isFalse);
    });

    test('copyWith 可以只替换译文，原文与时间不变', () {
      const LyricLine line = LyricLine(Duration(milliseconds: 500), '原文');
      final LyricLine translated = line.copyWith(translation: '译文');
      expect(translated.time, line.time);
      expect(translated.text, '原文');
      expect(translated.translation, '译文');
      expect(translated.hasTranslation, isTrue);
    });
  });

  group('KRC 明文解析', () {
    test('字级标签被去掉，拼成完整一行文本', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>[
            '[1000,2000]<0,400,0>今<400,400,0>天<800,1200,0>很好',
            '[3000,2000]<0,500,0>明<500,1500,0>天',
          ],
        ),
      );
      expect(_texts(document), <String>['今天很好', '明天']);
      expect(
        document.lines.first.time,
        const Duration(milliseconds: 1000),
      );
    });

    test('译文段按相同起始毫秒对齐到原文行', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>[
            '[1000,2000]<0,2000,0>今天很好',
            '[3000,2000]<0,2000,0>明天',
          ],
          trans: <String>[
            '[1000,2000]<0,2000,0>Today is fine',
            '[3000,2000]<0,2000,0>Tomorrow',
          ],
        ),
      );
      expect(_translations(document), <String>[
        'Today is fine',
        'Tomorrow',
      ]);
      expect(document.hasTranslation, isTrue);
    });

    test('原文行没有对应译文时译文为空，不串到其它行', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>[
            '[1000,2000]<0,2000,0>第一句',
            '[20000,2000]<0,2000,0>第二句',
          ],
          trans: <String>['[1000,2000]<0,2000,0>First'],
        ),
      );
      expect(_translations(document), <String>['First', '']);
    });

    test('起始毫秒偏差在容差内时按最接近的一条对齐', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>['[1000,2000]<0,2000,0>原文'],
          // 译文晚 200ms 起播：仍在 ±1000ms 容差内。
          trans: <String>['[1200,2000]<0,2000,0>偏移译文'],
        ),
      );
      expect(_translations(document), <String>['偏移译文']);
    });

    test('译文区间覆盖原文行起点时整句对齐（跨多行的长译文）', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>[
            '[1000,2000]<0,2000,0>第一行',
            '[3000,2000]<0,2000,0>第二行',
          ],
          // 一条 1000~5000ms 的译文覆盖两行原文的起点。
          trans: <String>['[1000,4000]<0,4000,0>一句长译文'],
        ),
      );
      expect(_translations(document), <String>['一句长译文', '一句长译文']);
    });

    test('超出容差的译文不硬贴（宁缺勿错）', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>['[10000,2000]<0,2000,0>原文'],
          // 译文时间差 5 秒，明显不是同一句，不贴。
          trans: <String>['[15000,2000]<0,2000,0>别的句子'],
        ),
      );
      expect(_translations(document), <String>['']);
      expect(document.hasTranslation, isFalse);
    });

    test('没有译文段时只有原文，hasTranslation 为 false', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(lyric: <String>['[1000,2000]<0,2000,0>只有原文']),
      );
      expect(_texts(document), <String>['只有原文']);
      expect(document.hasTranslation, isFalse);
      // 原始明文要保留下来，便于排查解析问题。
      expect(document.raw, contains('[language:lyric]'));
    });

    test('罗马音段不混进主歌词', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>['[1000,2000]<0,2000,0>今天'],
          trans: <String>['[1000,2000]<0,2000,0>Today'],
          romaLrc: <String>['[1000,2000]<0,2000,0>jin tian'],
        ),
      );
      expect(_texts(document), <String>['今天']);
      expect(_translations(document), <String>['Today']);
    });

    test('行时间乱序时按时间排序', () {
      final LyricDocument document = LyricDocument.parseKrc(
        _krc(
          lyric: <String>[
            '[5000,1000]<0,1000,0>第二句',
            '[1000,1000]<0,1000,0>第一句',
          ],
        ),
      );
      expect(_texts(document), <String>['第一句', '第二句']);
    });

    test('纯 LRC 内容解析不出主歌词，返回空文档以便回退', () {
      final LyricDocument document = LyricDocument.parseKrc(
        '[00:01.00]第一句\n[00:03.50]第二句\n',
      );
      expect(document.lines, isEmpty);
      expect(document.isEmpty, isTrue);
    });

    test('空内容返回空文档而不是抛异常', () {
      expect(LyricDocument.parseKrc('').lines, isEmpty);
      expect(LyricDocument.parseKrc('\n\n').lines, isEmpty);
    });
  });

  group('KRC base64 语言段（酷狗实际返回格式）', () {
    String krcWithSegment({
      required List<String> lyric,
      required List<List<String>> rows,
      int type = 1,
    }) {
      final StringBuffer buffer = StringBuffer()
        ..writeln('[id:\$00000000]')
        ..writeln('[ti:测试歌曲]')
        ..writeln(_languageSegment(rows, type: type));
      for (final String line in lyric) {
        buffer.writeln(line);
      }
      return buffer.toString();
    }

    test('语言段不吞掉后面的原文行，译文按行序号逐行对齐', () {
      final LyricDocument document = LyricDocument.parseKrc(
        krcWithSegment(
          lyric: <String>[
            '[4050,4000]<0,4000,0>Hello',
            '[8050,4000]<0,4000,0>World',
          ],
          rows: <List<String>>[
            <String>['你好'],
            <String>['世界'],
          ],
        ),
      );
      expect(_texts(document), <String>['Hello', 'World']);
      expect(_translations(document), <String>['你好', '世界']);
      expect(document.hasTranslation, isTrue);
    });

    test('原文段中间的空白时间行也占一行序号，避免整体错行', () {
      final LyricDocument document = LyricDocument.parseKrc(
        krcWithSegment(
          lyric: <String>[
            '[4050,4000]<0,4000,0>',
            '[8050,4000]<0,4000,0>Hello',
            '[12050,4000]<0,4000,0>World',
          ],
          rows: <List<String>>[
            <String>[''],
            <String>['你好'],
            <String>['世界'],
          ],
        ),
      );
      expect(_texts(document), <String>['Hello', 'World']);
      expect(_translations(document), <String>['你好', '世界']);
    });

    test('type == 0 的音译段不能被当成译文', () {
      final LyricDocument document = LyricDocument.parseKrc(
        krcWithSegment(
          lyric: <String>['[1000,2000]<0,2000,0>こんにちは'],
          rows: <List<String>>[
            <String>['konnichiwa'],
          ],
          type: 0,
        ),
      );
      expect(_texts(document), <String>['こんにちは']);
      expect(_translations(document), <String>['']);
      expect(document.hasTranslation, isFalse);
    });

    test('译文行数与原文行数不一致时，多出的行不贴、缺的行留空', () {
      final LyricDocument document = LyricDocument.parseKrc(
        krcWithSegment(
          lyric: <String>[
            '[1000,2000]<0,2000,0>Hello',
            '[3000,2000]<0,2000,0>World',
            '[5000,2000]<0,2000,0>Again',
          ],
          rows: <List<String>>[
            <String>['你好'],
          ],
        ),
      );
      expect(_texts(document), <String>['Hello', 'World', 'Again']);
      expect(_translations(document), <String>['你好', '', '']);
    });

    test('base64 段后接罗马音段时，罗马音仍被忽略', () {
      final LyricDocument document = LyricDocument.parseKrc(
        '${krcWithSegment(
          lyric: <String>['[1000,2000]<0,2000,0>Hello'],
          rows: <List<String>>[
            <String>['你好'],
          ],
        )}[language:romalrc]\n[1000,2000]<0,2000,0>ha lou\n',
      );
      expect(_texts(document), <String>['Hello']);
      expect(_translations(document), <String>['你好']);
    });

    test('损坏的 base64 正文不影响原文解析', () {
      final LyricDocument document = LyricDocument.parseKrc(
        '[id:\$00000000]\n[language:!!!notbase64!!!]\n'
        '[1000,2000]<0,2000,0>Hello\n',
      );
      expect(_texts(document), <String>['Hello']);
      expect(_translations(document), <String>['']);
    });
  });

  group('LRC 回退解析保持不变', () {
    test('逐行时间与文本正确', () {
      final LyricDocument document = LyricDocument.parse(
        '[ti:歌名]\n[00:01.00]第一句\n[00:03.50]第二句\n',
      );
      expect(_texts(document), <String>['第一句', '第二句']);
      expect(
        document.lines.last.time,
        const Duration(seconds: 3, milliseconds: 500),
      );
      // LRC 没有译文概念，回退结果不应带上翻译占位。
      expect(document.hasTranslation, isFalse);
      expect(_translations(document), <String>['', '']);
    });

    test('一行多时间标签会展开成多行，毫秒支持 2/3 位', () {
      final LyricDocument document = LyricDocument.parse(
        '[00:01.00][00:10.00]副歌\n[00:05.123]主歌\n',
      );
      expect(_texts(document), <String>['副歌', '主歌', '副歌']);
      expect(
        document.lines[1].time,
        const Duration(seconds: 5, milliseconds: 123),
      );
    });
  });
}
