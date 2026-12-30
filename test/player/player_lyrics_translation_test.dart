import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:txmusic/core/audio/i_audio_engine.dart';
import 'package:txmusic/core/network/kugou_client.dart';
import 'package:txmusic/core/network/kugou_providers.dart';
import 'package:txmusic/features/lyric/application/lyric_providers.dart';
import 'package:txmusic/features/lyric/domain/lyric_line.dart';
import 'package:txmusic/features/player/application/player_controller.dart';
import 'package:txmusic/features/player/data/song_url_resolver.dart';
import 'package:txmusic/features/player/presentation/player_page.dart';
import 'package:txmusic/features/settings/application/settings_controller.dart';
import 'package:txmusic/features/song/domain/song.dart';
import 'package:txmusic/theme/app_theme.dart';

import '../helpers/test_app_harness.dart';

/// 40 行、每行 5 秒的桩歌词：偶数行带译文，奇数行没有（模拟译文缺句）。
final List<LyricLine> _translatedLines = <LyricLine>[
  for (int i = 0; i < 40; i++)
    LyricLine(
      Duration(seconds: i * 5),
      '歌词第 $i 行',
      translation: i.isEven ? 'translation $i' : '',
    ),
];

/// 完全没有译文的桩歌词：用来确认不留空行。
final List<LyricLine> _plainLines = <LyricLine>[
  for (int i = 0; i < 40; i++) LyricLine(Duration(seconds: i * 5), '歌词第 $i 行'),
];

class _StubResolver extends SongUrlResolver {
  // 父类构造参数是私有字段 `_client`，Super 参数写法在这里不合法。
  // ignore: use_super_parameters
  _StubResolver(KugouClient client) : super(client);

  @override
  Future<ResolvedAudio> resolve(Song song, {String quality = '128'}) async =>
      ResolvedAudio(
        url: Uri.parse('https://example.com/${song.hash}.mp3'),
        backups: const <Uri>[],
        duration: song.duration,
      );
}

/// 固定「显示歌词翻译」开关的测试替身：不落盘，避免污染真实 settings.json。
class _FixedSettings extends SettingsController {
  _FixedSettings(this.enabled);

  final bool enabled;

  @override
  SettingsState build() => SettingsState(showLyricTranslation: enabled);
}

typedef _Harness = ({FakeAudioEngine engine, ProviderContainer container});

Future<_Harness> _pumpPlayerPage(
  WidgetTester tester, {
  required List<LyricLine> lines,
  bool showTranslation = true,
}) async {
  tester.view.physicalSize = const Size(1600, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final FakeAudioEngine engine = FakeAudioEngine();
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      ...buildTestOverrides(engine: engine),
      songUrlResolverProvider.overrideWith(
        (Ref ref) => _StubResolver(ref.watch(kugouClientProvider)),
      ),
      lyricLinesProvider.overrideWith((Ref ref, LyricKey key) async => lines),
      settingsControllerProvider.overrideWith(
        () => _FixedSettings(showTranslation),
      ),
    ],
  );
  addTearDown(container.dispose);

  await container
      .read(playerControllerProvider.notifier)
      .playSong(kTestSongs.first);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.dark(), home: const PlayerPage()),
    ),
  );
  await tester.pumpAndSettle();
  return (engine: engine, container: container);
}

/// 把播放位置推进到 [seconds]，触发歌词自动跟随滚动。
Future<void> _seekTo(WidgetTester tester, FakeAudioEngine engine, int seconds) async {
  engine.emit(const AudioEngineEvent.playing(true));
  await tester.pump();
  engine.emit(AudioEngineEvent.position(Duration(seconds: seconds)));
  await tester.pumpAndSettle();
}

double _lyricsOffset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

/// 取某段文字最终渲染出来的字号（合并 DefaultTextStyle 之后的效果）。
double _effectiveFontSize(WidgetTester tester, String text) {
  final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
    find.text(text),
  );
  return paragraph.text.style!.fontSize!;
}

void main() {
  testWidgets('带译文的歌词在主歌词下方显示译文', (WidgetTester tester) async {
    await _pumpPlayerPage(tester, lines: _translatedLines);

    // 第 0 行（当前行）与其译文都在。
    expect(find.text('歌词第 0 行'), findsOneWidget);
    expect(find.text('translation 0'), findsOneWidget);
    // 当前行译文在主歌词下方。
    expect(
      tester.getCenter(find.text('translation 0')).dy,
      greaterThan(tester.getCenter(find.text('歌词第 0 行')).dy),
    );
    // 译文比主歌词小一号（主歌词的样式来自 AnimatedDefaultTextStyle，
    // 需要从渲染段落上取合并后的有效字号）。
    final double mainSize = _effectiveFontSize(tester, '歌词第 0 行');
    final double transSize = _effectiveFontSize(tester, 'translation 0');
    expect(transSize, lessThan(mainSize));
  });

  testWidgets('带译文时行高放大到 76，自动跟随偏移同步按新行高计算', (
    WidgetTester tester,
  ) async {
    final _Harness harness = await _pumpPlayerPage(
      tester,
      lines: _translatedLines,
    );
    await _seekTo(tester, harness.engine, 100);

    // 第 20 行居中：20 * 76 = 1520。
    expect(_lyricsOffset(tester), closeTo(1520, 1));
    expect(find.text('歌词第 20 行'), findsOneWidget);
  });

  testWidgets('缺译文的那一行不渲染译文，行高保持一致不抖动', (
    WidgetTester tester,
  ) async {
    await _pumpPlayerPage(tester, lines: _translatedLines);

    // 第 1 行是奇数行（无译文）：只有主歌词，没有译文控件。
    expect(find.text('歌词第 1 行'), findsOneWidget);
    expect(find.text('translation 1'), findsNothing);
    // 行高仍统一为 76，避免有无译文交替时列表高度跳动。
    expect(
      tester.widget<ListView>(find.byType(ListView)).itemExtent,
      closeTo(76, 0.01),
    );
  });

  testWidgets('全曲没有译文时不占位，按原紧凑行高 56 排版', (WidgetTester tester) async {
    await _pumpPlayerPage(tester, lines: _plainLines);

    expect(find.byType(ListView), findsOneWidget);
    expect(find.textContaining('translation'), findsNothing);
    expect(
      tester.widget<ListView>(find.byType(ListView)).itemExtent,
      closeTo(56, 0.01),
    );
  });

  testWidgets('关闭「显示歌词翻译」后译文不显示且行高回到 56', (
    WidgetTester tester,
  ) async {
    final _Harness harness = await _pumpPlayerPage(
      tester,
      lines: _translatedLines,
      showTranslation: false,
    );
    await _seekTo(tester, harness.engine, 100);

    expect(find.textContaining('translation'), findsNothing);
    expect(find.text('歌词第 20 行'), findsOneWidget);
    // 关闭开关 → 回到单行 56：20 * 56 = 1120。
    expect(_lyricsOffset(tester), closeTo(1120, 1));
  });

  testWidgets('双击带译文行仍能 seek 到该行时间', (WidgetTester tester) async {
    final _Harness harness = await _pumpPlayerPage(
      tester,
      lines: _translatedLines,
    );
    final Finder target = find.text('歌词第 6 行');
    expect(target, findsOneWidget);

    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(target);
    await tester.pumpAndSettle();

    // 第 6 行 = 30 秒。
    expect(harness.engine.lastSeek, const Duration(seconds: 30));
  });
}
