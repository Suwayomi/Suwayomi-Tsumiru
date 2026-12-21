// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/settings/data/long_strip_padding_preference_migration.dart';
import 'package:tsumiru/src/features/settings/presentation/reader/widgets/reader_padding_slider/reader_padding_slider.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

void main() {
  test(
    'long-strip padding is seeded from Reader padding once, then independent',
    () async {
      SharedPreferences.setMockInitialValues({DBKeys.readerPadding.name: 0.2});
      final prefs = await SharedPreferences.getInstance();
      await migrateLongStripPaddingPreference(prefs);
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(longStripPaddingKeyProvider), 0.2);
      expect(container.read(longStripGapsPaddingKeyProvider), 0.2);

      container.read(readerPaddingKeyProvider.notifier).update(0.35);
      expect(container.read(longStripPaddingKeyProvider), 0.2);
      expect(container.read(longStripGapsPaddingKeyProvider), 0.2);

      expect(container.read(sidePaddingProviderFor(ReaderMode.webtoon)), 0.2);
      expect(
        container.read(sidePaddingProviderFor(ReaderMode.continuousVertical)),
        0.2,
      );
      expect(
        container.read(sidePaddingProviderFor(ReaderMode.singleHorizontalRTL)),
        0.35,
      );

      await prefs.setDouble(DBKeys.readerPadding.name, 0.5);
      await migrateLongStripPaddingPreference(prefs);
      expect(prefs.getDouble(DBKeys.longStripPadding.name), 0.2);
      expect(prefs.getDouble(DBKeys.longStripGapsPadding.name), 0.2);
    },
  );
}
