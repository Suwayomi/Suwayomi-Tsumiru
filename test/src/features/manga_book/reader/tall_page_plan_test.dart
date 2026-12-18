// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/infinity_continuous/tall_page_image.dart';

int? _strip(
  Size source, {
  double displayWidth = 400,
  double viewportHeight = 800,
  int? textureLimit,
  bool cutToScreens = true,
}) => tallPageStripHeight(
  source: source,
  displayWidth: displayWidth,
  viewportHeight: viewportHeight,
  textureLimit: textureLimit,
  cutToScreens: cutToScreens,
);

void main() {
  group('tallPageStripHeight with Split tall images on', () {
    test('keeps pages up to two screens whole', () {
      // 1000px wide drawn at 400dp: two 800dp screens = 4000 source px.
      expect(_strip(const Size(1000, 4000)), isNull);
    });

    test('cuts longer pages into strips of at most two screens', () {
      // Eight strips are needed; 30000 / 8 = 3750 rather than 7 × 4000 + 2000.
      expect(_strip(const Size(1000, 30000)), 3750);
    });

    test('never leaves a strip shorter than one screen', () {
      // One 800dp screen is 2000 source px, two screens are 4000.
      for (var height = 4001; height <= 60000; height += 499) {
        final strip = _strip(Size(1000, height.toDouble()))!;
        final count = (height / strip).ceil();
        final last = height - (count - 1) * strip;
        expect(strip, lessThanOrEqualTo(4000), reason: '$height');
        expect(strip, greaterThanOrEqualTo(2000), reason: '$height');
        expect(last, greaterThanOrEqualTo(2000), reason: '$height');
      }
      // Just over two screens: two strips of about one screen, not 4000 + 1.
      expect(_strip(const Size(1000, 4001)), 2001);
    });

    test('cuts even when the GPU has no texture limit', () {
      expect(_strip(const Size(1000, 30000)), isNotNull);
    });

    test('never exceeds the texture limit', () {
      expect(_strip(const Size(1000, 30000), textureLimit: 2048), 2000);
      expect(_strip(const Size(1000, 3000), textureLimit: 2048), isNotNull);
    });

    test('keeps wide sources at full resolution, capped per strip', () {
      // Capped at tallPageMaxStripHeight: 8 strips, 60000 / 8 = 7500.
      expect(_strip(const Size(4000, 60000)), 7500);
    });

    test('rejects degenerate sizes', () {
      expect(_strip(Size.zero), isNull);
      expect(_strip(const Size(1000, 30000), viewportHeight: 0), isNull);
    });
  });

  group('tallPageStripHeight with Split tall images off', () {
    test('shows pages whole when the GPU has no texture limit', () {
      expect(_strip(const Size(1000, 60000), cutToScreens: false), isNull);
    });

    test('shows pages under the texture limit whole', () {
      expect(
        _strip(
          const Size(1000, 12000),
          textureLimit: 16384,
          cutToScreens: false,
        ),
        isNull,
      );
    });

    test('still cuts pages over the texture limit', () {
      // Strips as tall as the limit allows, with no memory cap: two strips of
      // 10000 rather than three under tallPageMaxStripHeight.
      expect(
        _strip(
          const Size(1000, 20000),
          textureLimit: 16384,
          cutToScreens: false,
        ),
        10000,
      );
      expect(
        _strip(const Size(1000, 5000), textureLimit: 4096, cutToScreens: false),
        2500,
      );
    });
  });

  group('tallPageShouldCut', () {
    test('keeps animated pages whole', () {
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: true,
          cropBorders: false,
          lowRam: false,
        ),
        isFalse,
      );
    });

    test('keeps small Auto-crop pages whole except on low-RAM Android', () {
      // 800x16000 RGBA is ~51 MB, under the 64 MiB budget.
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: false,
        ),
        isFalse,
      );
      expect(
        tallPageShouldCut(
          size: const Size(800, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: true,
        ),
        isTrue,
      );
      expect(
        tallPageShouldCut(
          size: const Size(2000, 16000),
          isAnimated: false,
          cropBorders: true,
          lowRam: false,
        ),
        isTrue,
      );
    });
  });

  test('tallPageDisplayWidth follows the scale mode', () {
    const source = Size(1000, 30000);
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 400,
        horizontal: false,
        naturalSize: false,
      ),
      400,
    );
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 2000,
        horizontal: false,
        naturalSize: true,
      ),
      1000,
    );
    expect(
      tallPageDisplayWidth(
        source: source,
        crossAxisExtent: 900,
        horizontal: true,
        naturalSize: false,
      ),
      30,
    );
  });
}
