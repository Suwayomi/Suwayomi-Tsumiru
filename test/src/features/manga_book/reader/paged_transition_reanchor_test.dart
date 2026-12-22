// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/paged_display_window.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/paged_reader_viewport.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/paged_spread_mapping.dart';

void main() {
  testWidgets('offset toggles keep the WebUI page and never drift', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('paged-offset-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final page = File('${dir.path}/page.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=',
        ),
      );
    WindowChapter offsetChapter(bool offset) => WindowChapter(
      chapterId: 1,
      chapterName: 'Chapter 1',
      mapping: buildSpreadMapping(
        pageCount: 9,
        doublePages: true,
        splitWide: false,
        splitInvert: false,
        offsetDoublePages: offset,
        isWide: (_) => false,
      ),
      pages: List.filled(9, page.uri.toString()),
    );
    final controller = PagedReaderController();
    final progress = <(int, int)>[];
    Future<void> pump(bool offset) async {
      final window = buildPagedDisplayWindow(
        chapters: [offsetChapter(offset)],
        forceTransition: false,
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 600,
              height: 500,
              child: PagedReaderViewport(
                controller: controller,
                window: window,
                initialDisplayIndex: 0,
                axis: Axis.horizontal,
                reverse: false,
                animateTransitions: false,
                pageFit: BoxFit.contain,
                pageSize: null,
                pagesAtNaturalSize: false,
                mouseScrollSpeed: 1,
                centerMargin: CenterMarginType.none,
                rotateWide: false,
                rotateWideInvert: false,
                reversePair: false,
                offsetDoublePages: offset,
                cropBorders: false,
                onPageWide: (_, _, _) {},
                onChapterPageChanged: (id, raw) => progress.add((id, raw)),
                transitionBuilder: (_) => const SizedBox.shrink(),
                pinchEnabled: false,
                doubleTapToZoom: false,
                disableZoomIn: false,
                disableZoomOut: false,
                navigateToPan: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(false);
    controller.jumpToRaw(4);
    await tester.pumpAndSettle();
    // Slot (4,5) reports its furthest page.
    expect(progress.last, (1, 5));

    await pump(true);
    expect(progress.last, (1, 4));

    await pump(false);
    expect(progress.last, (1, 5));

    await pump(true);
    expect(progress.last, (1, 4));

    // The chapter's last spread reports its final page so the chapter is marked read.
    controller.jumpToRaw(7);
    await tester.pumpAndSettle();
    expect(progress.last, (1, 8));

    await pump(false);
    expect(progress.last, (1, 8));
    expect(tester.takeException(), isNull);
  });
}
