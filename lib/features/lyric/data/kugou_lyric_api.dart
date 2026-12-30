import 'dart:convert';

import '../../../core/network/json_utils.dart';
import '../../../core/network/kugou_client.dart';
import '../../song/domain/song.dart';
import '../domain/lyric_line.dart';

/// 歌词文档：解析后的逐行歌词 + 原始文本。
class LyricDocument {
  const LyricDocument({this.lines = const <LyricLine>[], this.raw = ''});

  final List<LyricLine> lines;
  final String raw;

  bool get isEmpty => lines.isEmpty;

  /// 是否有任意一行带译文 —— 播放页据此决定要不要给译文留位置。
  bool get hasTranslation => lines.any((LyricLine line) => line.hasTranslation);

  static const LyricDocument empty = LyricDocument();

  /// LRC 文本 → 逐行歌词。
  ///
  /// 兼容一行多时间标签（`[00:12.00][01:20.00]歌词`）、毫秒 2/3 位、
  /// 以及 `[ti:]` `[ar:]` 这类元信息行。
  static LyricDocument parse(String lrc) {
    final List<LyricLine> lines = <LyricLine>[];
    final RegExp tag = RegExp(r'\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
    for (final String rawLine in lrc.split(RegExp(r'\r\n|\r|\n'))) {
      final Iterable<RegExpMatch> matches = tag.allMatches(rawLine);
      if (matches.isEmpty) {
        continue;
      }
      final String text = rawLine.replaceAll(tag, '').trim();
      if (text.isEmpty) {
        continue;
      }
      for (final RegExpMatch match in matches) {
        final int minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final int seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final String rawMs = match.group(3) ?? '0';
        final int millis =
            int.tryParse(rawMs.padRight(3, '0').substring(0, 3)) ?? 0;
        lines.add(
          LyricLine(
            Duration(minutes: minutes, seconds: seconds, milliseconds: millis),
            text,
          ),
        );
      }
    }
    lines.sort((LyricLine a, LyricLine b) => a.time.compareTo(b.time));
    return LyricDocument(lines: lines, raw: lrc);
  }

  /// KRC 明文 → 逐行歌词（原文行 + `[language:trans]` 译文对齐）。
  ///
  /// 明文形如：
  /// ```text
  /// [id:$00000000]
  /// [ti:歌名]
  /// [language:lyric]
  /// [1000,2000]<0,500,0>今<500,500,0>天
  /// [language:trans]
  /// [1000,2000]<0,500,0>to<500,500,0>day
  /// ```
  /// 行首 `[startMs,durMs]` 是行时间，正文里的 `<offset,dur,0>` 是字级标签，
  /// 去掉标签拼起来就是整行文本。解析不出主歌词时返回空文档，由调用方回退 LRC。
  static LyricDocument parseKrc(String krc) {
    final List<LyricLine> lines = <LyricLine>[];
    // 与 [lines] 同下标：该行是原文段里的第几个时间行（含空文本行）。
    // base64 语言段的译文就是按这个序号逐行对齐的。
    final List<int> originRows = <int>[];
    // 旧格式里独立的译文时间行，按时间与原文对齐。
    final List<_KrcSpan> translations = <_KrcSpan>[];
    // 新格式（`[language:<base64>]`）解出来的逐行译文。
    List<String> encodedRows = const <String>[];
    // 0 = 原文段（默认），1 = 译文段，2 = 其它语言段（罗马音等，忽略），
    // 3 = base64 编码的语言段（译文在编码后的 JSON 里）。
    int segment = 0;
    int originRow = -1;
    for (final String rawLine in krc.split(RegExp(r'\r\n|\r|\n'))) {
      final String line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final String lower = line.toLowerCase();
      if (lower.startsWith('[language:')) {
        // 段标记：`[language:lyric]` 原文 / `[language:trans]` 译文 /
        // `[language:romalrc]` 等其它段直接跳过，避免罗马音混进主歌词。
        // `[language:<base64>]` 是译文资源行（酷狗当前实际返回的形状），
        // 它**不切换**后续行的归属 —— 实测后面紧跟的仍是原文行，
        // 这里只把译文解出来，段状态保持不变。
        final int next = _segmentOf(lower);
        if (next == 3) {
          if (encodedRows.isEmpty) {
            encodedRows = _decodeLanguagePayload(line);
          }
          continue;
        }
        segment = next;
        continue;
      }
      final RegExpMatch? match = _krcLinePattern.firstMatch(line);
      if (match == null) {
        // `[ti:]` `[ar:]` `[offset:]` `[hash:]` 等元信息行直接跳过。
        continue;
      }
      if (segment >= 2) {
        continue;
      }
      final int? startMs = int.tryParse(match.group(1) ?? '');
      if (startMs == null || startMs < 0) {
        continue;
      }
      final int durationMs = int.tryParse(match.group(2) ?? '') ?? 0;
      final String text = match
          .group(3)!
          .replaceAll(_krcWordTag, '')
          .replaceAll('\u0000', '')
          .trim();
      if (segment == 1) {
        if (text.isNotEmpty) {
          translations.add(_KrcSpan(startMs, durationMs, text));
        }
        continue;
      }
      // 原文段的行序号必须逐行累加（空行也占位），否则译文会整体错行。
      originRow += 1;
      if (text.isEmpty) {
        continue;
      }
      lines.add(LyricLine(Duration(milliseconds: startMs), text));
      originRows.add(originRow);
    }
    if (lines.isEmpty) {
      return LyricDocument(lines: const <LyricLine>[], raw: krc);
    }
    List<LyricLine> result = lines;
    if (encodedRows.isNotEmpty) {
      result = _attachRowTranslations(result, originRows, encodedRows);
    }
    if (translations.isNotEmpty) {
      translations.sort((_KrcSpan a, _KrcSpan b) => a.startMs.compareTo(b.startMs));
      result = _attachTranslations(result, translations);
    }
    result.sort((LyricLine a, LyricLine b) => a.time.compareTo(b.time));
    return LyricDocument(lines: result, raw: krc);
  }

  /// 识别 `[language:xxx]` 段标记：0 原文段 / 1 译文段 / 2 其它（忽略）/
  /// 3 base64 编码的语言段。
  static int _segmentOf(String lowerLine) {
    if (lowerLine.startsWith('[language:trans')) {
      return 1;
    }
    if (lowerLine.startsWith('[language:lyric')) {
      return 0;
    }
    final String body = lowerLine.substring('[language:'.length);
    final String value = body.endsWith(']')
        ? body.substring(0, body.length - 1)
        : body;
    if (value.length > 16 && _base64BodyPattern.hasMatch(value)) {
      return 3;
    }
    return 2;
  }

  /// 解 `[language:<base64>]` 段。正文是一段 JSON：
  /// `{"content":[{"type":1,"lyricContent":[["逐行译文"], ...]}, ...]}`
  /// 其中 `type == 1` 才是译文段（`type == 0` 是罗马音/拼音，不能当译文用）。
  /// 返回按行序号排列的译文，取不到就是空列表。
  static List<String> _decodeLanguagePayload(String line) {
    final String body = line.substring('[language:'.length).trim();
    final String encoded = body.endsWith(']')
        ? body.substring(0, body.length - 1).trim()
        : body;
    if (encoded.isEmpty || !_base64BodyPattern.hasMatch(encoded)) {
      return const <String>[];
    }
    try {
      final String padded = encoded + '=' * ((4 - encoded.length % 4) % 4);
      final String json = utf8.decode(
        base64Decode(padded),
        allowMalformed: true,
      );
      final Object? decoded = jsonDecode(json);
      final Object? segments = decoded is Map ? decoded['content'] : null;
      if (segments is! List) {
        return const <String>[];
      }
      Object? translation;
      for (final Object? item in segments) {
        if (item is Map && item['type'] is num && (item['type'] as num).toInt() == 1) {
          translation = item;
          break;
        }
      }
      final Object? rows = translation is Map ? translation['lyricContent'] : null;
      if (rows is! List) {
        return const <String>[];
      }
      final List<String> out = <String>[];
      for (final Object? row in rows) {
        if (row is List) {
          out.add(row.map((Object? piece) => piece is String ? piece : '').join().trim());
        } else if (row is String) {
          out.add(row.trim());
        } else {
          out.add('');
        }
      }
      return out;
    } on Object {
      return const <String>[];
    }
  }

  /// base64 正文允许的字符（不含空白，解码前不做替换）。
  static final RegExp _base64BodyPattern = RegExp(r'^[A-Za-z0-9+/=]+$');

  /// 新格式译文：第 N 行译文对应原文段第 N 个时间行，按序号直接贴上。
  static List<LyricLine> _attachRowTranslations(
    List<LyricLine> lines,
    List<int> originRows,
    List<String> rows,
  ) {
    final List<LyricLine> result = <LyricLine>[];
    for (int i = 0; i < lines.length; i++) {
      final int row = i < originRows.length ? originRows[i] : -1;
      if (row < 0 || row >= rows.length) {
        result.add(lines[i]);
        continue;
      }
      final String translation = rows[row].trim();
      result.add(
        translation.isEmpty ? lines[i] : lines[i].copyWith(translation: translation),
      );
    }
    return result;
  }

  /// KRC 行时间标签 `[startMs,durMs]`。
  static final RegExp _krcLinePattern = RegExp(r'^\[(\d+)\s*,\s*(\d+)\](.*)$');

  /// 字级标签 `<offset,dur,flag>`。
  static final RegExp _krcWordTag = RegExp(r'<[^>]*>');

  /// 译文与原文行的最大允许时间偏差（毫秒）：超出视为另一句，宁缺勿错。
  static const int _translationToleranceMs = 1000;

  /// 把译文按时间对齐到原文行上：
  /// 1. 起始毫秒完全相同 → 直接用；
  /// 2. 译文区间 `[start, start+dur)` 覆盖该行起点 → 用（跨多行的一整句译文）；
  /// 3. 否则取时间最接近的一条，且偏差不超过 [_translationToleranceMs]。
  static List<LyricLine> _attachTranslations(
    List<LyricLine> lines,
    List<_KrcSpan> translations,
  ) {
    final Map<int, String> byStart = <int, String>{};
    for (final _KrcSpan span in translations) {
      byStart.putIfAbsent(span.startMs, () => span.text);
    }
    final List<LyricLine> result = <LyricLine>[];
    for (final LyricLine line in lines) {
      if (line.hasTranslation) {
        // 已经由新格式（按行序号）贴上译文，不再覆盖。
        result.add(line);
        continue;
      }
      final int ms = line.time.inMilliseconds;
      final String translation =
          byStart[ms] ?? _nearestTranslation(translations, ms) ?? '';
      result.add(
        translation.isEmpty ? line : line.copyWith(translation: translation),
      );
    }
    return result;
  }

  /// 二分定位后，在相邻两条译文里挑时间最贴近的一条。
  static String? _nearestTranslation(List<_KrcSpan> spans, int ms) {
    int low = 0;
    int high = spans.length - 1;
    int index = -1;
    while (low <= high) {
      final int mid = (low + high) ~/ 2;
      if (spans[mid].startMs <= ms) {
        index = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (index >= 0) {
      final _KrcSpan span = spans[index];
      if (span.durationMs > 0 && span.startMs + span.durationMs > ms) {
        return span.text;
      }
    }
    _KrcSpan? best;
    int bestDelta = _translationToleranceMs + 1;
    for (final int candidate in <int>[index, index + 1]) {
      if (candidate < 0 || candidate >= spans.length) {
        continue;
      }
      final int delta = (spans[candidate].startMs - ms).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = spans[candidate];
      }
    }
    return best?.text;
  }
}

/// KRC 里的一条时间片段（原文行或译文行）。
class _KrcSpan {
  const _KrcSpan(this.startMs, this.durationMs, this.text);

  final int startMs;
  final int durationMs;
  final String text;
}

/// 歌词接口：`/search/lyric` 取候选 → `/lyric` 取正文。
class KugouLyricApi {
  KugouLyricApi(this._client);

  final KugouClient _client;

  Future<LyricDocument> load(Song song) async {
    if (song.hash.isEmpty) {
      return LyricDocument.empty;
    }
    String id = '';
    String accessKey = '';
    try {
      final Map<String, dynamic> search = await _client.getJson(
        '/search/lyric',
        query: <String, dynamic>{
          'hash': song.hash,
          'keywords': '${song.title} ${song.artist}'.trim(),
        },
      );
      final Object? candidates =
          search['candidates'] ??
          JsonUtils.asMap(search['data'])?['candidates'];
      final List<Map<String, dynamic>> list = JsonUtils.asMapList(candidates);
      if (list.isEmpty) {
        return LyricDocument.empty;
      }
      id = JsonUtils.str(list.first['id']);
      accessKey = JsonUtils.str(list.first['accesskey']);
    } on Object {
      return LyricDocument.empty;
    }
    if (id.isEmpty || accessKey.isEmpty) {
      return LyricDocument.empty;
    }

    // 1) 优先 KRC：服务端 `decode=true` 会把 KRC 解成明文，明文里同时带
    //    `[language:lyric]`（原文）与 `[language:trans]`（译文），能直接拿到翻译。
    final String krcText = await _fetchContent(id, accessKey, 'krc');
    if (krcText.isNotEmpty) {
      final LyricDocument krc = LyricDocument.parseKrc(krcText);
      if (krc.lines.isNotEmpty) {
        return krc;
      }
      // 服务端在 `contenttype != 0` 时会直接给 LRC 明文，顺手用掉，
      // 不必再发一次 fmt=lrc 的请求。
      final LyricDocument inlineLrc = LyricDocument.parse(krcText);
      if (inlineLrc.lines.isNotEmpty) {
        return inlineLrc;
      }
    }

    // 2) KRC 拿不到 / 解析不出主歌词：回退既有 LRC 链路，保证歌词不丢。
    final String lrcText = await _fetchContent(id, accessKey, 'lrc');
    if (lrcText.isEmpty) {
      return LyricDocument.empty;
    }
    return LyricDocument.parse(lrcText);
  }

  /// 请求 `/lyric` 正文并按需兜底解码；拿不到返回空串。
  ///
  /// [format] 取 `krc` / `lrc`，对应接口的 `fmt` 参数。
  Future<String> _fetchContent(
    String id,
    String accessKey,
    String format,
  ) async {
    final Map<String, dynamic> json;
    try {
      json = await _client.getJson(
        '/lyric',
        query: <String, dynamic>{
          'id': id,
          'accesskey': accessKey,
          'decode': 'true',
          'fmt': format,
          'charset': 'utf8',
        },
      );
    } on Object {
      return '';
    }
    final Map<String, dynamic>? data = JsonUtils.asMap(json['data']);
    final String text = JsonUtils.str(
      json['decodeContent'] ??
          data?['decodeContent'] ??
          json['content'] ??
          data?['content'],
    );
    if (text.isEmpty) {
      return '';
    }
    // 实测 `/lyric?decode=true` 的 `content` 仍是 base64 串（`decodeContent`
    // 也可能缺失），这里做兜底解码，否则播放页拿不到逐行歌词。
    return decodeIfBase64(text);
  }

  static final RegExp _base64Pattern = RegExp(r'^[A-Za-z0-9+/=\s]+$');

  /// 疑似 base64 的歌词正文 → 明文 LRC / KRC；已是明文时原样返回。
  static String decodeIfBase64(String raw) {
    final String text = raw.trim();
    if (text.isEmpty || text.contains('[')) {
      return text;
    }
    if (!_base64Pattern.hasMatch(text)) {
      return text;
    }
    try {
      final String decoded = utf8.decode(
        base64Decode(text.replaceAll(RegExp(r'\s'), '')),
        allowMalformed: true,
      );
      return decoded.trim().isEmpty ? text : decoded;
    } on Object {
      return text;
    }
  }
}
