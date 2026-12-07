// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/settings/presentation/general/general_screen.dart';
import 'package:tsumiru/src/features/settings/presentation/general/widgets/navigation_on_right_tile.dart';
import 'package:tsumiru/src/features/settings/search/settings_search_registry.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

void main() {
  const mobilePlatforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  const desktopPlatforms = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });

  for (final (platforms, visible) in [
    (mobilePlatforms, true),
    (desktopPlatforms, false),
  ]) {
    testWidgets(
      'General and search ${visible ? 'show' : 'hide'} the option across window sizes',
      variant: platforms,
      (tester) async {
        tester.view.physicalSize = const Size(669, 951);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);
        late List<SettingsSearchEntry> searchResults;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Consumer(
                builder: (context, ref, _) {
                  final l10n = AppLocalizations.of(context)!;
                  searchResults = matchSettingsEntries(
                    entries: generalSettingsSearchEntries,
                    l: l10n,
                    query: l10n.navigationOnRight,
                    isVisible: (entry) => entry.visible(ref, context),
                  );
                  return const GeneralScreen();
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tile = find.byType(NavigationOnRightTile);
        final toggle = find.descendant(of: tile, matching: find.byType(Switch));
        void expectVisibility() {
          expect(tile, visible ? findsOneWidget : findsNothing);
          expect(
            searchResults.map((entry) => entry.id),
            visible ? ['navigationOnRight'] : isEmpty,
          );
        }

        expectVisibility();
        if (visible) {
          expect(tester.widget<Switch>(toggle).value, isFalse);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(toggle).value, isTrue);
          expect(container.read(navigationOnRightProvider), isTrue);
          expect(prefs.getBool(DBKeys.navigationOnRight.name), isTrue);
        }

        tester.view.physicalSize = const Size(700, 400);
        await tester.pumpAndSettle();
        expectVisibility();
        if (visible) {
          expect(tester.widget<Switch>(toggle).value, isTrue);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(toggle).value, isFalse);
          expect(container.read(navigationOnRightProvider), isFalse);
          expect(prefs.getBool(DBKeys.navigationOnRight.name), isFalse);
        }
      },
    );
  }
}
