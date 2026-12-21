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
import 'package:tsumiru/src/constants/enum.dart';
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
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/misc/toast/toast.dart';
import 'package:tsumiru/src/utils/platform/platform_runtime.dart';
import 'package:tsumiru/src/utils/theme/app_theme_builder.dart';
import 'package:tsumiru/src/widgets/shell/detail_navigation_shell_screen.dart';
import 'package:tsumiru/src/widgets/shell/navigation_shell_screen.dart';

const _tabletWindow = Size(1280, 800);
const _mobilePlatforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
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
  NavigationSide? initialSide,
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
    if (initialSide != null) DBKeys.navigationSide.name: initialSide.index,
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
      updatesNewChapterCountProvider.overrideWithValue(const AsyncData(0)),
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

void main() {
  final einkTheme = buildAppTheme(
    theme: AppTheme.custom,
    brightness: Brightness.light,
    customSeed: Colors.black,
    amoled: false,
    eink: true,
  );

  testWidgets(
    'changing the navigation side keeps unsaved text',
    variant: _mobilePlatforms,
    (tester) async {
      final container = await _pumpShell(
        tester,
        size: _tabletWindow,
        detail: false,
        theme: einkTheme,
        locale: const Locale('en'),
      );
      final preference = container.read(navigationSideProvider.notifier);
      final field = find.byType(EditableText);
      await tester.enterText(find.byType(TextField), 'Retain this draft');
      await tester.pumpAndSettle();
      final draftState = tester.state(field);

      for (final side in NavigationSide.values) {
        preference.update(side);
        await tester.pumpAndSettle();
        expect(tester.state(field), same(draftState));
        expect(
          tester.widget<EditableText>(field).controller.text,
          'Retain this draft',
        );
      }
    },
  );
}
