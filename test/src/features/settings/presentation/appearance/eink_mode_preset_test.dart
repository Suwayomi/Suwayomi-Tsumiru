// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import 'package:tsumiru/src/features/settings/presentation/reader/widgets/reader_general_prefs/reader_general_prefs.dart';
import 'package:tsumiru/src/features/settings/presentation/reader/widgets/reader_paged_prefs/reader_paged_prefs.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

void main() {
  test('e-ink preset round trip restores custom values', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    // turnOn awaits a platform call; unwatched, the provider would be disposed
    // meanwhile once another test file has initialized the binding.
    container.listen(eInkModeProvider, (_, _) {});

    container.read(animatePageTransitionsProvider.notifier).update(true);
    container
        .read(readerBackgroundColorKeyProvider.notifier)
        .update(ReaderBackgroundColor.gray);
    container.read(flashOnPageChangeProvider.notifier).update(false);
    container.read(flashDurationProvider.notifier).update(5);
    container.read(flashPageIntervalProvider.notifier).update(3);
    container.read(flashColorKeyProvider.notifier).update(FlashColor.white);

    await container.read(eInkModeProvider.notifier).turnOn();

    expect(container.read(eInkModeProvider), isTrue);
    expect(container.read(animatePageTransitionsProvider), isFalse);
    expect(
      container.read(readerBackgroundColorKeyProvider),
      ReaderBackgroundColor.white,
    );
    expect(container.read(flashOnPageChangeProvider), isTrue);
    expect(container.read(flashDurationProvider), 5);
    expect(container.read(flashPageIntervalProvider), 6);
    expect(container.read(flashColorKeyProvider), FlashColor.white);

    container.read(flashDurationProvider.notifier).update(9);
    container.read(flashColorKeyProvider.notifier).update(FlashColor.black);

    container.read(eInkModeProvider.notifier).turnOff();

    expect(container.read(eInkModeProvider), isFalse);
    expect(container.read(animatePageTransitionsProvider), isTrue);
    expect(
      container.read(readerBackgroundColorKeyProvider),
      ReaderBackgroundColor.gray,
    );
    expect(container.read(flashOnPageChangeProvider), isFalse);
    expect(container.read(flashPageIntervalProvider), 3);
    expect(container.read(flashDurationProvider), 9);
    expect(container.read(flashColorKeyProvider), FlashColor.black);
    expect(container.read(eInkSnapshotProvider), isNull);
  });
}
