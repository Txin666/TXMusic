import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/kugou_providers.dart';
import '../../song/domain/song.dart';
import '../data/kugou_lyric_api.dart';
import '../domain/lyric_line.dart';

/// 歌词缓存键：hash 定位音源，歌名/歌手用于 `/search/lyric` 的候选匹配。
///
/// 用 record 而不是拼字符串，天然具备值相等，Riverpod family 缓存才不会失效。
typedef LyricKey = ({String hash, String title, String artist});

LyricKey lyricKeyOf(Song song) =>
    (hash: song.hash, title: song.title, artist: song.artist);

/// 歌词文档（逐行 + 原文）。
final lyricDocumentProvider = FutureProvider.family<LyricDocument, LyricKey>((
  Ref ref,
  LyricKey key,
) {
  return ref
      .watch(kugouLyricApiProvider)
      .load(
        Song(
          id: key.hash,
          title: key.title,
          artist: key.artist,
          hash: key.hash,
        ),
      );
});

/// 仅逐行歌词，供歌词视图直接消费。
///
/// 每行自带可选 [LyricLine.translation]（KRC 译文段对齐后的结果），
/// 播放页据此决定是否渲染译文；无译文的歌 translation 为空串。
/// 直接复用 [lyricDocumentProvider] 的同一个 family key，不会二次请求接口。
final lyricLinesProvider = FutureProvider.family<List<LyricLine>, LyricKey>((
  Ref ref,
  LyricKey key,
) async {
  final LyricDocument document = await ref.watch(
    lyricDocumentProvider(key).future,
  );
  return document.lines;
});

/// 当前歌曲歌词是否带译文，供 UI 决定是否需要为译文预留行高。
///
/// 同样建立在 [lyricDocumentProvider] 之上，不产生额外网络请求。
final lyricHasTranslationProvider = Provider.family<bool, LyricKey>((
  Ref ref,
  LyricKey key,
) {
  return ref.watch(lyricDocumentProvider(key)).value?.hasTranslation ?? false;
});
