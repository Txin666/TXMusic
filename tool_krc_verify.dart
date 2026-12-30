import 'dart:io';

import 'package:txmusic/features/lyric/data/kugou_lyric_api.dart';
import 'package:txmusic/features/lyric/domain/lyric_line.dart';

void main() {
  final String path =
      r'C:\Users\tengxin\AppData\Roaming\Tencent\Marvis\User\oAN1i2SOTaZmVZU1HYdltzesTyuc\workspace\conv_ad053b376ea449cda54315e58f9f0985\temp\krc_en.txt';
  final String krc = File(path).readAsStringSync();
  final LyricDocument doc = LyricDocument.parseKrc(krc);
  final int withTrans = doc.lines.where((LyricLine l) => l.hasTranslation).length;
  stdout.writeln('lines=${doc.lines.length} withTranslation=$withTrans hasTranslation=${doc.hasTranslation}');
  for (final LyricLine l in doc.lines.take(12)) {
    stdout.writeln('${l.time.inMilliseconds}ms | ${l.text} || ${l.translation}');
  }
  final List<LyricLine> sample = doc.lines
      .where((LyricLine l) => l.hasTranslation)
      .skip(4)
      .take(6)
      .toList();
  for (final LyricLine l in sample) {
    stdout.writeln('SAMPLE ${l.time.inMilliseconds}ms | ${l.text} || ${l.translation}');
  }
}
