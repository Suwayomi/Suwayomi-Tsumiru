// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
// With "Ignore safe area" on, the page draws under side insets (iPhone Duo's
// cover-screen status column, a notch in landscape), so the reader chrome
// keeps its other controls clear while the side seek bar can use a wide column.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter_page/chapter_page_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/controller/reader_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/brand_page_seekbar.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/chrome_extents.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_bottom_controls.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_chrome.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_side_seekbar.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_top_bar.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_utils_bar.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

import 'reader_test_fixtures.dart';

// iPhone Duo's outer display, closed and upright: the status bar and camera
// take a full-height column down the right edge.
const _window = Size(466, 678);
const _column = 84.0;

Future<void> _pumpChrome(
  WidgetTester tester, {
  required EdgeInsets insets,
  bool useBottomSeekBar = false,
  bool showSideSeekBar = true,
  bool ignoreSafeArea = true,
  bool expandUtilsBar = true,
  Map<String, Object> prefValues = const {},
}) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(prefValues);
  final prefs = await SharedPreferences.getInstance();
  final visibility = ValueNotifier(true);
  addTearDown(visibility.dispose);
  final utilsBarExpanded = ValueNotifier(expandUtilsBar);
  addTearDown(utilsBarExpanded.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        chapterProvider(
          chapterId: 1,
        ).overrideWithBuild((ref, _) => testChapter()),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(padding: insets, viewPadding: insets),
              child: SafeArea(
                left: !ignoreSafeArea,
                right: !ignoreSafeArea,
                top: !ignoreSafeArea,
                bottom: !ignoreSafeArea,
                child: ReaderChrome(
                  manga: testManga(),
                  chapter: testChapter(),
                  chapterPages: ChapterPagesDto(
                    chapter: ChapterPagesChapterDto(id: 1, pageCount: 3),
                    pages: const ['a', 'b', 'c'],
                  ),
                  currentIndex: 0,
                  totalPageCount: null,
                  visibility: visibility,
                  utilsBarExpanded: utilsBarExpanded,
                  useBottomSeekBar: useBottomSeekBar,
                  showSideSeekBar: showSideSeekBar,
                  scrollDirection: Axis.vertical,
                  onPreviousChapter: () {},
                  onNextChapter: () {},
                  resolvedReaderMode: ReaderMode.webtoon,
                  autoScrollSupported: true,
                  reverseSeekBar: false,
                  onChanged: (_) {},
                  onOpenSettings: () {},
                  onOpenReaderMode: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // Let the chrome measure its bars and settle the side seek bar.
  await tester.pumpAndSettle();
}

/// Controls outside the side seek bar, which has its own placement checks.
Iterable<Rect> _controlRects() {
  final controls = find.byWidgetPredicate(
    (widget) => widget is IconButton || widget is BrandPageSeekBar,
  );
  final sideSeekBarControls = find.descendant(
    of: find.byType(ReaderSideSeekBar),
    matching: controls,
  );
  return controls
      .evaluate()
      .toSet()
      .difference(sideSeekBarControls.evaluate().toSet())
      .map((element) {
        final box = element.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      });
}

void _expectClear({double left = 0, double right = 0}) {
  final rects = _controlRects().toList();
  expect(rects, isNotEmpty);
  for (final rect in rects) {
    expect(rect.left, greaterThanOrEqualTo(left - 0.01), reason: '$rect');
    expect(
      rect.right,
      lessThanOrEqualTo(_window.width - right + 0.01),
      reason: '$rect',
    );
  }
}

Rect _barBackground<T extends Widget>(WidgetTester tester) => tester.getRect(
  find.descendant(of: find.byType(T), matching: find.byType(Material)).first,
);

void main() {
  testWidgets('side seek bar sits below the status bar in the right column', (
    tester,
  ) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(right: _column),
      expandUtilsBar: false,
    );

    _expectClear(right: _column);
    final seekBar = tester.getRect(find.byType(ReaderSideSeekBar));
    expect(seekBar.center.dx, _window.width - _column / 2);
    expect(seekBar.left, greaterThanOrEqualTo(_window.width - _column));
    expect(seekBar.right, lessThanOrEqualTo(_window.width));
    expect(seekBar.top, 160 + 8);
  });

  testWidgets('side seek bar clears taller top chrome in a column', (
    tester,
  ) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(top: 160, right: _column),
    );

    final chromeBottom = tester.getRect(find.byType(ReaderUtilsBar)).bottom;
    expect(chromeBottom, greaterThan(160));
    expect(
      tester.getRect(find.byType(ReaderSideSeekBar)).top,
      chromeBottom + 8,
    );
  });

  testWidgets('right-handed side seek bar clears a narrow right inset', (
    tester,
  ) async {
    await _pumpChrome(tester, insets: const EdgeInsets.only(right: 59));

    _expectClear(right: 59);
    final seekBar = tester.getRect(find.byType(ReaderSideSeekBar));
    expect(seekBar.right, _window.width - 59 - 6);
    expect(seekBar.top, tester.getRect(find.byType(ReaderUtilsBar)).bottom + 8);
  });

  testWidgets('bar backgrounds still run under the column', (tester) async {
    await _pumpChrome(tester, insets: const EdgeInsets.only(right: _column));

    for (final rect in [
      _barBackground<ReaderTopBar>(tester),
      _barBackground<ReaderUtilsBar>(tester),
      tester.getRect(
        find
            .descendant(
              of: find.byType(ReaderBottomControls),
              matching: find.byType(Card),
            )
            .last,
      ),
    ]) {
      expect(rect.left, 0);
      expect(rect.right, _window.width);
    }
  });

  testWidgets('bottom seek bar row stays out of the column', (tester) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(right: _column),
      useBottomSeekBar: true,
      showSideSeekBar: false,
    );

    expect(find.byType(BrandPageSeekBar), findsOneWidget);
    _expectClear(right: _column);
  });

  testWidgets('left-handed side seek bar uses a 72 pt left column', (
    tester,
  ) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(left: 72),
      expandUtilsBar: false,
      prefValues: const {'leftHandedVerticalSeekbar': true},
    );

    _expectClear(left: 72);
    final seekBar = tester.getRect(find.byType(ReaderSideSeekBar));
    expect(seekBar.center.dx, 72 / 2);
    expect(seekBar.left, greaterThanOrEqualTo(0));
    expect(seekBar.right, lessThanOrEqualTo(72));
    expect(seekBar.top, 160 + 8);
  });

  testWidgets('left-handed side seek bar stays opposite a right column', (
    tester,
  ) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(right: _column),
      prefValues: const {'leftHandedVerticalSeekbar': true},
    );

    _expectClear(right: _column);
    final seekBar = tester.getRect(find.byType(ReaderSideSeekBar));
    expect(seekBar.left, 6);
    expect(seekBar.top, tester.getRect(find.byType(ReaderUtilsBar)).bottom + 8);
  });

  testWidgets('left-handed side seek bar clears a left inset', (tester) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.symmetric(horizontal: 59),
      prefValues: const {'leftHandedVerticalSeekbar': true},
    );

    _expectClear(left: 59, right: 59);
    expect(tester.getRect(find.byType(ReaderSideSeekBar)).left, 59 + 6);
  });

  testWidgets('centred controls centre on the screen beside a column', (
    tester,
  ) async {
    await _pumpChrome(tester, insets: const EdgeInsets.only(right: _column));

    final toolbar = find
        .descendant(
          of: find.byType(ReaderBottomControls),
          matching: find.byType(Card),
        )
        .last;
    final buttons = find
        .descendant(of: toolbar, matching: find.byType(IconButton))
        .evaluate()
        .map((element) {
          final box = element.renderObject! as RenderBox;
          return box.localToGlobal(Offset.zero) & box.size;
        })
        .toList();
    expect(buttons, hasLength(greaterThan(1)));
    final left = buttons.map((rect) => rect.left).reduce(math.min);
    final right = buttons.map((rect) => rect.right).reduce(math.max);
    expect((left + right) / 2, moreOrLessEquals(_window.width / 2));

    final chevron = tester.getRect(
      find
          .descendant(
            of: find.byType(ReaderUtilsBar),
            matching: find.byType(IconButton),
          )
          .last,
    );
    expect(chevron.center.dx, moreOrLessEquals(_window.width / 2));
    // The page number shows through the toolbar between its middle buttons,
    // so it has to share the toolbar's centre.
    expect(
      tester.getCenter(find.text('1 / 3')).dx,
      moreOrLessEquals(_window.width / 2),
    );
    _expectClear(right: _column);
  });

  testWidgets('page number makes way while the controls show', (tester) async {
    await _pumpChrome(tester, insets: EdgeInsets.zero);

    double opacity() => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.text('1 / 3'),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;

    expect(opacity(), 0);
    tester.widget<ReaderChrome>(find.byType(ReaderChrome)).visibility.value =
        false;
    await tester.pumpAndSettle();
    expect(opacity(), 1);
  });

  group('balancedSideInsets', () {
    const column = EdgeInsets.only(right: _column);

    test('takes the larger inset on both sides when there is room', () {
      expect(
        balancedSideInsets(column, width: 434, contentWidth: 192),
        const EdgeInsets.symmetric(horizontal: _column),
      );
    });

    test('gives back the smaller side until the content fits', () {
      expect(
        balancedSideInsets(column, width: 434, contentWidth: 288),
        const EdgeInsets.only(left: 62, right: _column),
      );
    });

    test('never goes below either inset', () {
      expect(
        balancedSideInsets(
          const EdgeInsets.only(left: 20, right: _column),
          width: 300,
          contentWidth: 288,
        ),
        const EdgeInsets.only(left: 20, right: _column),
      );
      expect(
        balancedSideInsets(
          const EdgeInsets.only(left: 59),
          width: 800,
          contentWidth: 288,
        ),
        const EdgeInsets.symmetric(horizontal: 59),
      );
    });
  });

  testWidgets('no side insets leaves the layout as it was', (tester) async {
    await _pumpChrome(tester, insets: EdgeInsets.zero);

    expect(
      tester.getRect(find.byType(ReaderSideSeekBar)).right,
      _window.width - 6,
    );
    final controls = _controlRects().toList();
    expect(
      controls.map((rect) => rect.right).reduce((a, b) => a > b ? a : b),
      greaterThan(_window.width - _column),
    );
  });

  testWidgets('side seek bar keeps its usual gap inside SafeArea', (
    tester,
  ) async {
    await _pumpChrome(
      tester,
      insets: const EdgeInsets.only(right: _column),
      ignoreSafeArea: false,
    );

    final chrome = find.byType(ReaderChrome);
    expect(readerChromeSideInsets(tester.element(chrome)), EdgeInsets.zero);
    expect(tester.getRect(chrome).right, _window.width - _column);
    _expectClear(right: _column);
    final seekBar = tester.getRect(find.byType(ReaderSideSeekBar));
    expect(seekBar.right, _window.width - _column - 6);
    expect(seekBar.top, tester.getRect(find.byType(ReaderUtilsBar)).bottom + 8);
  });
}
