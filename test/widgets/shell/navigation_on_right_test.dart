// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
import 'package:tsumiru/src/features/offline/data/offline_nav_status.dart';
import 'package:tsumiru/src/features/settings/presentation/general/widgets/navigation_on_right_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/misc/toast/toast.dart';
import 'package:tsumiru/src/utils/platform/platform_runtime.dart';
import 'package:tsumiru/src/utils/theme/app_theme_builder.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_brand.dart';
import 'package:tsumiru/src/widgets/shell/big_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/shell/desktop_sidebar.dart';
import 'package:tsumiru/src/widgets/shell/detail_navigation_shell_screen.dart';
import 'package:tsumiru/src/widgets/shell/navigation_shell_screen.dart';

const _railWindow = Size(700, 400);
const _foldableWindow = Size(669, 951);
const _tabletWindow = Size(1280, 800);
const _desktopWindow = Size(1400, 900);
const _mobilePlatforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});
const _desktopPlatforms = TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.linux,
});

class _NoUpdatesAboutRepository extends Fake implements AboutRepository {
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

Future<ProviderContainer> _pumpShell(
  WidgetTester tester, {
  required Size size,
  bool? onRight,
  bool detail = false,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final prevDesktop = debugDesktopPlatformOverride;
  final prevMacOS = debugMacOSOverride;
  final mobile =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  debugDesktopPlatformOverride = !mobile;
  debugMacOSOverride = defaultTargetPlatform == TargetPlatform.macOS;
  addTearDown(() {
    debugDesktopPlatformOverride = prevDesktop;
    debugMacOSOverride = prevMacOS;
  });
  const windowManager = MethodChannel('window_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(windowManager, (call) async {
    if (call.method == 'isMaximized') return false;
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(windowManager, null));

  SharedPreferences.setMockInitialValues({
    DBKeys.navigationOnRight.name: ?onRight,
  });
  final prefs = await SharedPreferences.getInstance();
  final shell = detail
      ? ShellRoute(
          builder: (_, _, child) => DetailNavigationShellScreen(child: child),
          routes: [GoRoute(path: '/', builder: (_, _) => const _DraftPage())],
        )
      : StatefulShellRoute.indexedStack(
          builder: (_, _, child) => NavigationShellScreen(child: child),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(path: '/', builder: (_, _) => const _DraftPage()),
              ],
            ),
          ],
        );
  final router = GoRouter(routes: [shell]);
  addTearDown(router.dispose);
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      downloadsPausedBadgeProvider.overrideWithValue(false),
      extensionUpdateBadgeCountProvider.overrideWithValue(const AsyncData(0)),
      settledAccountAccessProvider.overrideWithValue(
        AccountAccess(capability: AccountCapability.unknown),
      ),
      serverUpdateAlertsRepositoryProvider.overrideWithValue(
        _NoServerUpdateAlerts(),
      ),
      aboutRepositoryProvider.overrideWithValue(_NoUpdatesAboutRepository()),
      packageInfoProvider.overrideWithValue(
        PackageInfo(
          appName: 'Tsumiru',
          packageName: 'test',
          version: '1',
          buildNumber: '1',
        ),
      ),
      toastProvider.overrideWithValue(null),
      updateRunningSocketProvider.overrideWithValue(const AsyncData(false)),
      updateProgressSummaryProvider.overrideWithValue(const AsyncData(null)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        theme: theme,
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

class _DraftPage extends StatelessWidget {
  const _DraftPage();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: TextField()));
}

Rect _railBounds(WidgetTester tester) =>
    tester.getRect(find.byType(BigScreenNavigationBar));

Border _navigationBorder(WidgetTester tester) {
  final box = find.descendant(
    of: find.byType(BigScreenNavigationBar),
    matching: find.byWidgetPredicate((widget) {
      if (widget is! DecoratedBox) return false;
      final decoration = widget.decoration;
      final border = decoration is BoxDecoration ? decoration.border : null;
      return border is Border &&
          border.top == BorderSide.none &&
          border.bottom == BorderSide.none;
    }),
  );
  final decoration =
      tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
  return decoration.border! as Border;
}

void main() {
  final einkTheme = buildAppTheme(
    theme: AppTheme.custom,
    brightness: Brightness.light,
    customSeed: Colors.black,
    amoled: false,
    eink: true,
  );

  for (final (detail, shellName) in [(false, 'main'), (true, 'detail')]) {
      for (final (size, navigationType) in [
        (_foldableWindow, DesktopSidebar),
        (_tabletWindow, DesktopSidebar),
        (_railWindow, NavigationRail),
      ]) {
      testWidgets(
        '$shellName shell moves $navigationType and its divider without remounting the body',
        variant: _mobilePlatforms,
        (tester) async {
          final container = await _pumpShell(
            tester,
            size: size,
            detail: detail,
            theme: einkTheme,
          );
          final preference = container.read(navigationOnRightProvider.notifier);
          final colors = einkTheme.colorScheme;
          final divider = BorderSide(
            color: navigationType == DesktopSidebar
                ? colors.outlineVariant
                : colors.outline,
          );
          expect(container.read(navigationOnRightProvider), isFalse);
          expect(find.byType(navigationType), findsOneWidget);
          expect(_railBounds(tester).left, 0);
          expect(_navigationBorder(tester), Border(right: divider));
          if (size == _tabletWindow) {
            expect(tester.getRect(find.byType(DesktopBrandRow)).left, 0);
          }

          await tester.enterText(find.byType(TextField), 'Retain this draft');
          await tester.pumpAndSettle();
          final field = find.byType(EditableText);
          final draftState = tester.state(field);

          preference.update(true);
          await tester.pumpAndSettle();
          expect(_railBounds(tester).right, size.width);
          expect(_navigationBorder(tester), Border(left: divider));
          if (size == _tabletWindow) {
            expect(
              tester.getRect(find.byType(DesktopBrandRow)).right,
              size.width,
            );
          }
          expect(tester.state(field), same(draftState));
          expect(
            tester.widget<EditableText>(field).controller.text,
            'Retain this draft',
          );
          expect(Directionality.of(tester.element(field)), TextDirection.ltr);

          preference.update(false);
          await tester.pumpAndSettle();
          expect(_railBounds(tester).left, 0);
          expect(_navigationBorder(tester), Border(right: divider));
          if (size == _tabletWindow) {
            expect(tester.getRect(find.byType(DesktopBrandRow)).left, 0);
          }
          expect(tester.state(field), same(draftState));
        },
      );
    }

    testWidgets(
      '$shellName shell keeps the sidebar and divider in place on desktop',
      variant: _desktopPlatforms,
      (tester) async {
        await _pumpShell(
          tester,
          size: _desktopWindow,
          onRight: true,
          detail: detail,
        );
        final sidebar = find.byType(DesktopSidebar);
        expect(sidebar, findsOneWidget);
        expect(_railBounds(tester).left, 0);
        final colors = Theme.of(tester.element(sidebar)).colorScheme;
        expect(
          _navigationBorder(tester),
          Border(right: BorderSide(color: colors.outlineVariant)),
        );
      },
    );
  }

  for (final (size, navigationType) in [
    (_foldableWindow, DesktopSidebar),
    (_railWindow, NavigationRail),
  ]) {
    testWidgets(
      '$navigationType follows an RTL locale and keeps its divider on the inner edge',
      variant: _mobilePlatforms,
      (tester) async {
        await _pumpShell(
          tester,
          size: size,
          onRight: false,
          theme: einkTheme,
          locale: const Locale('ar'),
        );
        final navigation = find.byType(navigationType);
        expect(navigation, findsOneWidget);
        expect(
          Directionality.of(tester.element(navigation)),
          TextDirection.rtl,
        );
        expect(_railBounds(tester).right, size.width);
        final colors = einkTheme.colorScheme;
        expect(
          _navigationBorder(tester),
          Border(
            left: BorderSide(
              color: navigationType == DesktopSidebar
                  ? colors.outlineVariant
                  : colors.outline,
            ),
          ),
        );
      },
    );
  }
}
