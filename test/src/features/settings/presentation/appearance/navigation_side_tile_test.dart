// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/appearance_screen.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import 'package:tsumiru/src/features/settings/search/settings_search_registry.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/widgets/popup_widgets/radio_list_popup.dart';

void main() {
  const mobilePlatforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  const desktopPlatforms = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });

  testWidgets('search opens Appearance and highlights Navigation side', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final entry = appearanceSettingsSearchEntries.singleWhere(
      (entry) => entry.id == 'navigationSide',
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => entry.open(context),
              child: const Text('Open search result'),
            ),
          ),
        ),
        GoRoute(
          path: '/more/settings/appearance',
          builder: (_, _) => const AppearanceScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open search result'));
    await tester.pumpAndSettle();

    expect(find.byType(AppearanceScreen), findsOneWidget);
    expect(find.byType(NavigationSideTile).hitTestable(), findsOneWidget);
    final highlight = tester.state<SettingsHighlightScopeState>(
      find.byType(SettingsHighlightScope),
    );
    expect(highlight.isDelivered('navigationSide'), isTrue);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }, variant: mobilePlatforms);

  for (final (platforms, visible) in [
    (mobilePlatforms, true),
    (desktopPlatforms, false),
  ]) {
    for (final (size, desktopShell) in [
      (const Size(400, 800), false),
      (const Size(669, 951), true),
      (const Size(1280, 800), true),
    ]) {
      testWidgets(
        'Appearance and search ${visible ? 'show' : 'hide'} Navigation side at $size',
        variant: platforms,
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          );
          addTearDown(container.dispose);
          late AppLocalizations l10n;
          late List<SettingsSearchEntry> searchResults;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Consumer(
                  builder: (context, ref, _) {
                    l10n = AppLocalizations.of(context)!;
                    searchResults = matchSettingsEntries(
                      entries: appearanceSettingsSearchEntries,
                      l: l10n,
                      query: l10n.navigationSide,
                      isVisible: (entry) => entry.visible(ref, context),
                    );
                    return const AppearanceScreen();
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final settingsList = find.byWidgetPredicate(
            (widget) =>
                widget is ListView && widget.scrollDirection == Axis.vertical,
          );
          await tester.drag(settingsList, const Offset(0, -1500));
          await tester.pumpAndSettle();

          final tile = find.byType(NavigationSideTile);
          expect(tile, visible ? findsOneWidget : findsNothing);
          expect(
            find.text(l10n.navigationBar),
            visible || !desktopShell ? findsOneWidget : findsNothing,
          );
          for (final type in [
            ShowNavUpdatesTile,
            ShowNavHistoryTile,
            ShowNavDownloadsTile,
            AlwaysShowNavLabelsTile,
          ]) {
            expect(
              find.byType(type),
              desktopShell ? findsNothing : findsOneWidget,
            );
          }
          expect(
            generalSettingsSearchEntries.map((entry) => entry.id),
            isNot(contains('navigationSide')),
          );
          expect(
            searchResults.map((entry) => entry.id),
            visible ? ['navigationSide'] : isEmpty,
          );
          if (!visible) return;
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();

          expect(searchResults.single.breadcrumb(l10n), l10n.appearance);
          final listTile = find.descendant(
            of: tile,
            matching: find.byType(ListTile),
          );
          String subtitle() =>
              (tester.widget<ListTile>(listTile).subtitle! as Text).data!;
          expect(subtitle(), l10n.navigationSideDefault);
          expect(container.read(navigationSideProvider), NavigationSide.system);
          for (final (current, next, label) in [
            (
              NavigationSide.system,
              NavigationSide.left,
              l10n.navigationSideLeft,
            ),
            (
              NavigationSide.left,
              NavigationSide.right,
              l10n.navigationSideRight,
            ),
            (
              NavigationSide.right,
              NavigationSide.system,
              l10n.navigationSideDefault,
            ),
          ]) {
            await tester.tap(tile);
            await tester.pumpAndSettle();
            final popup = find.byType(RadioListPopup<NavigationSide>);
            final radioList = tester.widget<RadioListPopup<NavigationSide>>(
              popup,
            );
            expect(radioList.optionList, NavigationSide.values);
            expect(radioList.value, current);
            await tester.tap(
              find.descendant(of: popup, matching: find.text(label)),
            );
            await tester.pumpAndSettle();

            expect(subtitle(), label);
            expect(prefs.getInt(DBKeys.navigationSide.name), next.index);
            container.invalidate(navigationSideProvider);
            await tester.pumpAndSettle();
            expect(container.read(navigationSideProvider), next);
            expect(subtitle(), label);
          }
        },
      );
    }
  }
}
