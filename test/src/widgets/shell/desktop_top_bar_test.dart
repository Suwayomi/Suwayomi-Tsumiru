// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/offline/data/offline_nav_status.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/platform/platform_runtime.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_brand.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_title_bar.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_top_bar.dart';
import 'package:tsumiru/src/widgets/shell/big_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/shell/desktop_sidebar.dart';
import 'package:tsumiru/src/widgets/tsumiru_logo.dart';
import 'package:window_manager/window_manager.dart';


void _mockWindowManager() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('window_manager'), (
        call,
      ) async {
        if (call.method == 'isMaximized') return false;
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null),
  );
}

List<dynamic> _overrides(SharedPreferences prefs) => [
  sharedPreferencesProvider.overrideWithValue(prefs),
  downloadsPausedBadgeProvider.overrideWith((ref) => false),
  extensionUpdateBadgeCountProvider.overrideWith((ref) async => 0),
  updatesNewChapterCountProvider.overrideWith((ref) async => 0),
];

Widget _app(Widget body) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: body),
);

/// The shell frame: the bar above the sidebar, with the bar drawn only where
/// the shells draw it (desktop app in the desktop layout).
Widget _frame() => Builder(
  builder: (context) => Column(
    children: [
      if (showsMergedTopBar(context)) const DesktopTopBar(),
      Expanded(
        child: Row(
          children: [
            BigScreenNavigationBar(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
            ),
            const Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
    ],
  ),
);

Future<void> _pumpFrame(
  WidgetTester tester,
  SharedPreferences prefs, {
  Size size = const Size(1400, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  _mockWindowManager();
  await tester.pumpWidget(
    ProviderScope(overrides: [..._overrides(prefs)], child: _app(_frame())),
  );
  await tester.pumpAndSettle();
}

Future<void> pumpRoute(
  WidgetTester tester,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  _mockWindowManager();
  SharedPreferences.setMockInitialValues(const {});
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        // The bar lives in the shells, inside the Navigator (under its
        // Overlay, which the tooltips need) — mirror that here.
        path: '/',
        builder: (context, state) => Scaffold(
          body: Column(
            children: [
              const DesktopTopBar(),
              Expanded(
                child: Row(
                  children: [
                    BigScreenNavigationBar(
                      selectedIndex: 0,
                      onDestinationSelected: (_) {},
                    ),
                    Expanded(
                      child: TopBarSlot(
                        minWidth: 500,
                        content: const SizedBox(
                          height: 40,
                          child: Center(child: Text('Toolbar')),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [..._overrides(prefs)],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {




  testWidgets('merged bar at narrow widths and macOS rail', (tester) async {
    addTearDown(() {
      debugDesktopPlatformOverride = null;
      debugAndroidOverride = null;
      debugMacOSOverride = null;
    });

    // Non-macOS desktop: one bar above the sidebar, window chrome, drag area.
    debugDesktopPlatformOverride = true;
    debugMacOSOverride = false;
    SharedPreferences.setMockInitialValues(const {});
    var prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs);
    expect(find.byType(DesktopTopBar), findsOneWidget);
    expect(find.byType(DesktopTitleBar), findsNothing);
    final barRect = tester.getRect(find.byType(DesktopTopBar));
    final sidebarRect = tester.getRect(find.byType(DesktopSidebar));
    expect(sidebarRect.top, barRect.bottom);
    expect(find.byType(WindowCaptionButton), findsNWidgets(3));
    expect(
      tester.getRect(find.byType(DragToMoveArea)),
      tester.getRect(find.byType(DesktopTopBar)),
    );

    await tester.tap(find.byIcon(FluentIcons.panel_left_24_regular));
    await tester.pumpAndSettle();
    expect(find.byType(TsumiruLogo), findsNothing);
    await tester.tap(find.byIcon(FluentIcons.panel_left_24_regular));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(DesktopSidebar)).width,
      DesktopSidebar.expandedWidth,
    );
    expect(tester.takeException(), isNull);

    // A stored collapsed preference keeps the brand block inside the rail.
    await tester.pumpWidget(const SizedBox.shrink());
    SharedPreferences.setMockInitialValues(const {'sidebarExpanded': false});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs);
    expect(
      tester.getSize(find.byType(DesktopSidebar)).width,
      DesktopSidebar.collapsedWidth,
    );
    final expandButton = find.descendant(
      of: find.byType(DesktopTopBar),
      matching: find.byType(DesktopBrandExpandButton),
    );
    expect(expandButton, findsOneWidget);
    final collapsedBar = tester.getRect(find.byType(DesktopTopBar));
    final buttonRect = tester.getRect(expandButton);
    expect(buttonRect.left, greaterThanOrEqualTo(collapsedBar.left));
    expect(
      buttonRect.right,
      lessThanOrEqualTo(collapsedBar.left + DesktopSidebar.collapsedWidth),
    );
    expect(tester.takeException(), isNull);

    // Hosted web: the same bar, never window chrome.
    await tester.pumpWidget(const SizedBox.shrink());
    debugDesktopPlatformOverride = false;
    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs);
    expect(find.byType(DesktopTopBar), findsOneWidget);
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(find.byType(DragToMoveArea), findsNothing);
    expect(find.byType(WindowCaptionButton), findsNothing);
    expect(find.byType(TsumiruLogo), findsOneWidget);
    expect(find.text('Tsumiru'), findsOneWidget);
    expect(find.byIcon(FluentIcons.panel_left_24_regular), findsOneWidget);
    final webBar = tester.getRect(find.byType(DesktopTopBar));
    final webSidebar = tester.getRect(find.byType(DesktopSidebar));
    expect(webSidebar.top, webBar.bottom);

    await tester.tap(find.byIcon(FluentIcons.panel_left_24_regular));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(DesktopSidebar)).width,
      DesktopSidebar.collapsedWidth,
    );
    expect(find.text('Tsumiru'), findsNothing);
    await tester.tap(find.byIcon(FluentIcons.panel_left_24_regular));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(DesktopSidebar)).width,
      DesktopSidebar.expandedWidth,
    );
    expect(find.text('Tsumiru'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Android tablet at the same desktop width draws the same bar.
    await tester.pumpWidget(const SizedBox.shrink());
    debugAndroidOverride = true;
    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs, size: const Size(1200, 900));
    expect(find.byType(DesktopTopBar), findsOneWidget);
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(find.byType(DragToMoveArea), findsNothing);
    expect(find.byType(WindowCaptionButton), findsNothing);
    expect(find.byType(TsumiruLogo), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Phone: no bar at all.
    await tester.pumpWidget(const SizedBox.shrink());
    debugAndroidOverride = null;
    debugDesktopPlatformOverride = null;
    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs, size: const Size(412, 900));
    expect(find.byType(DesktopTopBar), findsNothing);
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(tester.takeException(), isNull);

    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    await pumpRoute(tester, const Size(600, 900));
    expect(find.byType(DesktopTitleBar), findsNothing);
    final narrowBar = tester.getRect(find.byType(DesktopTopBar));
    final narrowSidebar = tester.getRect(find.byType(DesktopSidebar));
    expect(narrowBar.height, kDesktopTopBarHeight);
    expect(narrowSidebar.top, narrowBar.bottom);
    expect(narrowSidebar.width, DesktopSidebar.collapsedWidth);
    expect(find.byType(DesktopBrandExpandButton), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpRoute(tester, const Size(1400, 900));
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(find.byType(DesktopTopBar), findsOneWidget);
    final mergedBar = tester.getRect(find.byType(DesktopTopBar));
    final toolbar = tester.getRect(find.text('Toolbar'));
    expect(mergedBar.contains(toolbar.topCenter), isTrue);
    expect(mergedBar.contains(toolbar.bottomCenter), isTrue);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    debugMacOSOverride = true;
    await pumpRoute(tester, const Size(700, 900));
    expect(find.byType(DesktopTitleBar), findsNothing);
    expect(find.byType(WindowCaptionButton), findsNothing);
    expect(find.byType(DesktopBrandExpandButton), findsNothing);
    expect(
      tester.getSize(find.byType(DesktopTopBar)).height,
      kDesktopTopBarHeight,
    );
    expect(
      tester.getSize(find.byType(DesktopSidebar)).width,
      DesktopSidebar.macCollapsedWidth,
    );
    expect(tester.takeException(), isNull);

    // The macOS expanded brand row leads the sidebar with logo, name and
    // collapse chevron, and the bar keeps only the inset.
    await tester.pumpWidget(const SizedBox.shrink());
    SharedPreferences.setMockInitialValues(const {});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs);
    final sidebar = find.byType(DesktopSidebar);
    final bar = find.byType(DesktopTopBar);
    expect(tester.getSize(sidebar).width, DesktopSidebar.expandedWidth);
    expect(
      find.descendant(of: bar, matching: find.byType(TsumiruLogo)),
      findsNothing,
    );
    expect(
      find.descendant(of: bar, matching: find.byIcon(FluentIcons.panel_left_24_regular)),
      findsNothing,
    );
    expect(
      find.descendant(of: sidebar, matching: find.byType(TsumiruLogo)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('Tsumiru')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.byIcon(FluentIcons.panel_left_24_regular)),
      findsOneWidget,
    );
    expect(find.byType(DesktopBrandRow), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    SharedPreferences.setMockInitialValues(const {'sidebarExpanded': false});
    prefs = await SharedPreferences.getInstance();
    await _pumpFrame(tester, prefs);
    final collapsedSidebar = find.byType(DesktopSidebar);
    final button = find.byType(DesktopBrandExpandButton);
    expect(button, findsOneWidget);
    expect(
      find.descendant(of: collapsedSidebar, matching: find.byIcon(FluentIcons.panel_left_24_regular)),
      findsOneWidget,
    );
    expect(find.byIcon(FluentIcons.chevron_right_24_regular), findsNothing);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(collapsedSidebar).width,
      DesktopSidebar.expandedWidth,
    );
    expect(find.byType(DesktopBrandRow), findsOneWidget);
    expect(find.text('Tsumiru'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });




}
