// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_theme.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/about/data/about_repository.dart';
import 'package:tsumiru/src/features/about/data/app_update.dart';
import 'package:tsumiru/src/features/about/data/server_update_alerts_repository.dart';
import 'package:tsumiru/src/features/about/domain/about/about_dto.dart';
import 'package:tsumiru/src/features/about/presentation/about/controllers/about_controller.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/offline/data/offline_nav_status.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/theme/app_theme_builder.dart';
import 'package:tsumiru/src/widgets/shell/big_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/shell/navigation_shell_screen.dart';
import 'package:tsumiru/src/widgets/shell/small_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/side_inset_safe_area.dart';

const _window = Size(466, 678);

void _setRightInset(WidgetTester tester, double right) {
  tester.view.padding = FakeViewPadding(top: 24, right: right, bottom: 34);
  tester.view.viewPadding = tester.view.padding;
}

Future<SharedPreferences> _setUp(
  WidgetTester tester, {
  bool alwaysShowLabels = true,
}) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    DBKeys.showNavUpdates.name: false,
    DBKeys.showNavDownloads.name: false,
    DBKeys.alwaysShowNavLabels.name: alwaysShowLabels,
  });
  return SharedPreferences.getInstance();
}

Future<void> _pumpRail(
  WidgetTester tester,
  SharedPreferences prefs, {
  required int selectedIndex,
  required ValueChanged<int> onDestinationSelected,
  bool eink = false,
  bool inSideColumn = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        downloadsPausedBadgeProvider.overrideWithValue(false),
        extensionUpdateBadgeCountProvider.overrideWithValue(const AsyncData(0)),
        updatesNewChapterCountProvider.overrideWithValue(const AsyncData(0)),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildAppTheme(
          theme: AppTheme.indigoNight,
          brightness: Brightness.light,
          customSeed: Colors.indigo,
          amoled: false,
          eink: eink,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 72,
              height: 600,
              child: BigScreenNavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
                inSideColumn: inSideColumn,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _NoAboutUpdates extends Fake implements AboutRepository {
  @override
  Future<AboutDto?> getAbout() async => null;

  @override
  Future<AsyncValue<AppUpdateInfo?>> checkUpdate() async =>
      const AsyncData(null);
}

class _NoServerUpdateAlerts extends Fake
    implements ServerUpdateAlertsRepository {
  @override
  Future<ServerUpdateAlertSettings?> settings() async => null;
}

Future<GoRouter> _pumpShell(
  WidgetTester tester,
  SharedPreferences prefs,
) async {
  final router = GoRouter(
    initialLocation: '/library',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, child) => NavigationShellScreen(child: child),
        branches: [
          for (final name in [
            'library',
            'updates',
            'history',
            'browse',
            'downloads',
            'more',
          ])
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/$name',
                  builder: (context, state) =>
                      Scaffold(body: Text('branch $name')),
                ),
              ],
            ),
        ],
      ),
      GoRoute(
        path: '/cover',
        builder: (context, state) => const Scaffold(body: Text('opaque route')),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        downloadsPausedBadgeProvider.overrideWithValue(false),
        extensionUpdateBadgeCountProvider.overrideWithValue(const AsyncData(0)),
        updatesNewChapterCountProvider.overrideWithValue(const AsyncData(0)),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unknown),
        ),
        packageInfoProvider.overrideWithValue(
          PackageInfo(
            appName: 'Tsumiru',
            packageName: 'test',
            version: '1',
            buildNumber: '1',
          ),
        ),
        aboutRepositoryProvider.overrideWithValue(_NoAboutUpdates()),
        serverUpdateAlertsRepositoryProvider.overrideWithValue(
          _NoServerUpdateAlerts(),
        ),
        updateRunningSocketProvider.overrideWithValue(const AsyncData(null)),
        updateProgressSummaryProvider.overrideWithValue(const AsyncData(null)),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => SideInsetSafeArea(child: child!),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('side-column rail is flat with fitted, bottom-aligned tabs', (
    tester,
  ) async {
    final prefs = await _setUp(tester);
    final selectedBranches = <int>[];
    await _pumpRail(
      tester,
      prefs,
      selectedIndex: 3,
      onDestinationSelected: selectedBranches.add,
    );

    final railFinder = find.byType(NavigationRail);
    final rail = tester.widget<NavigationRail>(railFinder);
    expect(rail.groupAlignment, 1);
    expect(rail.backgroundColor, Colors.transparent);
    expect(rail.elevation, isNull);
    expect(rail.labelType, NavigationRailLabelType.all);
    expect(rail.destinations, hasLength(3));
    expect(rail.selectedIndex, 1);

    final material = tester.widget<Material>(
      find.descendant(of: railFinder, matching: find.byType(Material)).first,
    );
    expect(material.color, Colors.transparent);
    expect(material.elevation, 0);

    final labels = rail.destinations.map((destination) {
      final fitted = destination.label as FittedBox;
      expect(fitted.fit, BoxFit.scaleDown);
      final label = fitted.child! as Text;
      expect(label.maxLines, 1);
      expect(label.softWrap, isFalse);
      return label.data;
    });
    expect(labels, ['Library', 'Browse', 'More']);
    expect(find.text('Updates'), findsNothing);
    expect(find.text('Downloads'), findsNothing);

    final rect = tester.getRect(railFinder);
    expect(rect.width, 72);
    expect(
      tester.getTopLeft(find.text('Library')).dy,
      greaterThan(rect.center.dy),
    );
    expect(
      tester.getBottomLeft(find.text('More')).dy,
      greaterThan(rect.bottom - 32),
    );

    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(selectedBranches, [3, 5]);
  });

  testWidgets('all compact tabs fit below the status area at 2x text size', (
    tester,
  ) async {
    final prefs = await _setUp(tester);
    await prefs.setBool(DBKeys.showNavUpdates.name, true);
    await prefs.setBool(DBKeys.showNavDownloads.name, true);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    _setRightInset(tester, 84);
    await _pumpShell(tester, prefs);

    final rail = find.byType(NavigationRail);
    final rect = tester.getRect(rail);
    expect(rect, const Rect.fromLTRB(382, 160, 466, 644));
    expect(MediaQuery.textScalerOf(tester.element(rail)).scale(10), 20);
    expect(
      tester.widget<NavigationRail>(rail).labelType,
      NavigationRailLabelType.all,
    );
    final labels = find.descendant(of: rail, matching: find.byType(Text));
    expect(labels, findsNWidgets(5));
    expect(labels.hitTestable(), findsNWidgets(5));
    final scrollable = find.descendant(
      of: find.byType(BigScreenNavigationBar),
      matching: find.byType(Scrollable),
    );
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('E-ink keeps selected labels and omits the side-column border', (
    tester,
  ) async {
    final prefs = await _setUp(tester, alwaysShowLabels: false);
    final railFinder = find.byType(NavigationRail);
    final railBorder = find.ancestor(
      of: railFinder,
      matching: find.byWidgetPredicate((widget) {
        if (widget is! DecoratedBox ||
            widget.position != DecorationPosition.foreground) {
          return false;
        }
        final decoration = widget.decoration;
        final border = decoration is BoxDecoration ? decoration.border : null;
        return border is Border && border.right.style == BorderStyle.solid;
      }),
    );

    await _pumpRail(
      tester,
      prefs,
      selectedIndex: 4,
      onDestinationSelected: (_) {},
      eink: true,
    );
    final rail = tester.widget<NavigationRail>(railFinder);
    expect(rail.labelType, NavigationRailLabelType.selected);
    expect(rail.selectedIndex, isNull);
    expect(rail.backgroundColor, Colors.transparent);
    expect(railBorder, findsNothing);

    await _pumpRail(
      tester,
      prefs,
      selectedIndex: 3,
      onDestinationSelected: (_) {},
      eink: true,
      inSideColumn: false,
    );
    expect(railBorder, findsOneWidget);
    expect(tester.widget<NavigationRail>(railFinder).elevation, isNull);
  });

  testWidgets('a root dialog disables the side-column tabs until dismissed', (
    tester,
  ) async {
    final prefs = await _setUp(tester);
    _setRightInset(tester, 72);
    final router = await _pumpShell(tester, prefs);
    final rail = find.byType(NavigationRail);
    final browse = find.descendant(of: rail, matching: find.text('Browse'));
    final ignoringPointer = find.ancestor(
      of: rail,
      matching: find.byWidgetPredicate(
        (widget) => widget is IgnorePointer && widget.ignoring,
      ),
    );
    final excludingSemantics = find.ancestor(
      of: rail,
      matching: find.byWidgetPredicate(
        (widget) => widget is ExcludeSemantics && widget.excluding,
      ),
    );

    expect(tester.widget<NavigationRail>(rail).selectedIndex, 0);
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('branch library')),
        builder: (context) => const AlertDialog(title: Text('Root dialog')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Root dialog'), findsOneWidget);

    await tester.tap(browse, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 0);
    expect(ignoringPointer, findsOneWidget);
    expect(excludingSemantics, findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Root dialog'), findsNothing);
    expect(find.text('branch library'), findsOneWidget);
    expect(ignoringPointer, findsNothing);
    expect(excludingSemantics, findsNothing);

    await tester.tap(browse);
    await tester.pumpAndSettle();
    expect(find.text('branch browse'), findsOneWidget);
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 1);
  });

  testWidgets('compact shell moves tabs to the inset and hides them on cover', (
    tester,
  ) async {
    final prefs = await _setUp(tester);
    final router = await _pumpShell(tester, prefs);
    final bottom = find.byType(SmallScreenNavigationBar);
    final side = find.byType(BigScreenNavigationBar, skipOffstage: false);
    final rail = find.byType(NavigationRail);

    expect(bottom, findsOneWidget);
    expect(side, findsNothing);

    _setRightInset(tester, 71);
    await tester.pumpAndSettle();
    expect(bottom, findsOneWidget);
    expect(side, findsNothing);
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    expect(find.text('branch browse'), findsOneWidget);

    _setRightInset(tester, 72);
    await tester.pumpAndSettle();
    expect(bottom, findsNothing);
    expect(tester.widget<BigScreenNavigationBar>(side).inSideColumn, isTrue);
    expect(tester.getRect(rail), const Rect.fromLTRB(394, 160, 466, 644));
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 1);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('branch more'), findsOneWidget);
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 2);

    unawaited(router.push<void>('/cover'));
    await tester.pumpAndSettle();
    expect(find.text('opaque route'), findsOneWidget);
    expect(side, findsNothing);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('branch more'), findsOneWidget);
    expect(tester.widget<NavigationRail>(rail).selectedIndex, 2);

    _setRightInset(tester, 0);
    await tester.pumpAndSettle();
    expect(side, findsNothing);
    expect(bottom, findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
  });
}
