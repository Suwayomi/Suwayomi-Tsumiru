// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'constants/app_constants.dart';
import 'constants/app_sizes.dart';
import 'constants/app_theme.dart';
import 'features/auth/presentation/reauth_banner.dart';
import 'features/local_server/presentation/local_server_startup_gate.dart';
import 'features/notifications/controller/notifications_controller.dart';
import 'features/notifications/data/background/notification_worker.dart';
import 'features/notifications/data/local_notification_service.dart';
import 'features/settings/presentation/appearance/widgets/app_theme_selector/app_theme_providers.dart';
import 'features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import 'features/settings/presentation/appearance/widgets/is_true_black/is_true_black_tile.dart';
import 'features/settings/presentation/general/widgets/force_portrait_tile.dart';
import 'features/settings/presentation/general/widgets/hide_status_bar_tile.dart';
import 'features/settings/presentation/incognito/incognito_mode.dart';
import 'features/settings/widgets/app_theme_mode_tile/app_theme_mode_tile.dart';
import 'global_providers/global_providers.dart';
import 'l10n/generated/app_localizations.dart';
import 'routes/router_config.dart';
import 'utils/extensions/custom_extensions.dart';
import 'utils/launch_url_in_web.dart';
import 'utils/misc/toast/toast.dart';
import 'utils/motion/reduce_motion.dart';
import 'utils/platform/supports_local_notifications.dart';
import 'utils/theme/app_theme_builder.dart';
import 'widgets/custom_circular_progress_indicator.dart';
import 'widgets/deferred_listenable_builder.dart';
import 'widgets/desktop/desktop_page_frame.dart';
import 'widgets/desktop/desktop_window_scaffold.dart';
import 'widgets/side_inset_safe_area.dart';
import 'widgets/web_page_title.dart';

class TsumiruApp extends HookConsumerWidget {
  const TsumiruApp({super.key, this.sessionChanging = false});

  final bool sessionChanging;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routes = ref.watch(routerConfigProvider);

    // Initialization also drains a cold-start notification tap; Android and iOS settings are required.
    useEffect(() {
      if (kIsWeb || !supportsLocalNotifications) {
        return null;
      }
      bool allowed(NotificationPayload payload) =>
          context.mounted &&
          (!payload.requiresSession ||
              ref
                  .read(notificationsControllerProvider)
                  .acceptsNotification(payload));

      void go(NotificationPayload p) {
        if (!allowed(p)) return;
        if (p.isUpdateErrors) {
          routes.go(const LibraryUpdateErrorsRoute().location);
        } else if (p.mangaId != null && p.chapterId != null) {
          routes.go(
            ReaderRoute(mangaId: p.mangaId!, chapterId: p.chapterId!).location,
          );
        } else {
          routes.go(const UpdatesRoute().location);
        }
      }

      void onResponse(NotificationResponse r) {
        final action = r.actionId;
        if (action == kNotifActionMarkRead || action == kNotifActionDownload) {
          final payload = NotificationPayload.decode(r.payload);
          if (allowed(payload)) handleNotificationAction(action, r.payload);
          return;
        }
        final raw = r.payload;
        if (raw != null && raw.startsWith('url:')) {
          launchUrlInWeb(context, raw.substring(4), ref.read(toastProvider));
          return;
        }
        final p = NotificationPayload.decode(r.payload);
        if (!allowed(p)) return;
        if (action == kNotifActionView && p.mangaId != null) {
          routes.go(MangaRoute(mangaId: p.mangaId!).location);
        } else {
          go(p);
        }
      }

      final service = LocalNotificationService();
      service
          .init(onTap: onResponse, onBackgroundTap: notificationActionCallback)
          .then((_) async {
            final launch = await service.launchPayload();
            if (launch != null) go(launch);
          });
      return null;
    }, const []);

    final themeMode = ref.watch(appThemeModeProvider);
    final appLocale = ref.watch(l10nProvider);
    final appTheme = ref.watch(appThemeKeyProvider) ?? AppTheme.indigoNight;
    final customSeed = ref.watch(customThemeColorProvider);
    final isTrueBlack = ref.watch(isTrueBlackProvider).ifNull();
    applyForcePortrait(ref.watch(forcePortraitProvider).ifNull());
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    return MaterialApp.router(
      themeAnimationStyle: einkMode ? AnimationStyle.noAnimation : null,
      builder: (context, child) {
        final toastWrapped = AppSystemUiPolicy(
          child: SideInsetSafeArea(child: FToastBuilder()(context, child)),
        );
        final themed = ScrollbarTheme(
          data: context.windowSizeClass >= WindowSizeClass.medium
              ? wideScreenScrollbarTheme(Theme.of(context).colorScheme)
              : const ScrollbarThemeData(),
          child: ReduceMotionScope(
            child: DesktopWindowScaffold(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Offstage(
                    offstage: sessionChanging,
                    child: TickerMode(
                      enabled: !sessionChanging,
                      child: ReauthBannerHost(
                        child: kIsWeb
                            ? _WebTitleBridge(
                                routes: routes,
                                child: _IncognitoNotificationBridge(
                                  child: toastWrapped,
                                ),
                              )
                            : _IncognitoNotificationBridge(child: toastWrapped),
                      ),
                    ),
                  ),
                  const LocalServerStartupGate(),
                  if (sessionChanging)
                    const Scaffold(
                      body: Center(child: BusyCircularProgressIndicator()),
                    ),
                ],
              ),
            ),
          ),
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: Theme.of(context).appBarTheme.systemOverlayStyle!,
          child: themed,
        );
      },
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(
        theme: appTheme,
        brightness: Brightness.light,
        customSeed: Color(customSeed ?? 0xFF7C7BFF),
        amoled: false,
        eink: einkMode,
      ),
      darkTheme: buildAppTheme(
        theme: appTheme,
        brightness: Brightness.dark,
        customSeed: Color(customSeed ?? 0xFF7C7BFF),
        amoled: isTrueBlack,
        eink: einkMode,
      ),
      themeMode: einkMode ? ThemeMode.light : (themeMode ?? ThemeMode.system),
      scrollBehavior: einkMode
          ? const EinkScrollBehavior()
          : const AppScrollBehavior(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        // gen-l10n's list registers flutter/material's delegates, not material_ui's.
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: appLocale,
      routerConfig: routes,
    );
  }
}

class AccountSessionLoading extends ConsumerWidget {
  const AccountSessionLoading({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appThemeModeProvider) ?? ThemeMode.system;
    final brightness = switch (mode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    return Theme(
      data: buildAppTheme(
        theme: ref.watch(appThemeKeyProvider) ?? AppTheme.indigoNight,
        brightness: brightness,
        customSeed: Color(ref.watch(customThemeColorProvider) ?? 0xFF7C7BFF),
        amoled: ref.watch(isTrueBlackProvider).ifNull(),
        eink: ref.watch(eInkModeProvider).ifNull(),
      ),
      child: const Directionality(
        textDirection: TextDirection.ltr,
        child: Material(child: Center(child: BusyCircularProgressIndicator())),
      ),
    );
  }
}

class _WebTitleBridge extends StatelessWidget {
  const _WebTitleBridge({required this.routes, required this.child});

  final GoRouter routes;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Imperative pops update the delegate only; pushes also need the route-information provider.
    return DeferredListenableBuilder(
      listenable: Listenable.merge([
        routes.routerDelegate,
        routes.routeInformationProvider,
      ]),
      builder: (context, _) =>
          WebPageTitle(uri: _titleUri(routes), child: child),
    );
  }
}

// Read imperative matches for pushed URIs; before the first route, only the provider URI is safe.
Uri _titleUri(GoRouter routes) {
  final configuration = routes.routerDelegate.currentConfiguration;
  if (configuration.isEmpty) {
    return routes.routeInformationProvider.value.uri;
  }
  RouteMatchBase route = configuration.matches.last;
  while (route is ShellRouteMatch && route.matches.isNotEmpty) {
    route = route.matches.last;
  }
  if (route is ImperativeRouteMatch) return route.matches.uri;
  return configuration.uri;
}

// Must be below MaterialApp because context.l10n is null above it.
class _IncognitoNotificationBridge extends ConsumerWidget {
  const _IncognitoNotificationBridge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final incognitoTitle = context.l10n.notificationIncognitoTitle;
      final incognitoBody = context.l10n.notificationIncognitoBody;
      ref.listen<bool>(incognitoModeProvider, (_, on) async {
        final service = LocalNotificationService();
        await service.init();
        if (on) {
          await service.showIncognito(incognitoTitle, incognitoBody);
        } else {
          await service.cancelIncognito();
        }
      });
    }
    return child;
  }
}

/// E-ink panels smear with glow and stretch effects, so this drops both.
class EinkScrollBehavior extends AppScrollBehavior {
  const EinkScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// Adds mouse and trackpad drag scrolling to the default wheel/touch behavior.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (axisDirectionToAxis(details.direction) == Axis.horizontal) return child;
    final scrollable = context.widget;
    // Flutter omits physics from ScrollableDetails in the scrollbar builder.
    for (
      var physics =
          details.physics ??
          (scrollable is Scrollable ? scrollable.physics : null);
      physics != null;
      physics = physics.parent
    ) {
      if (!physics.allowUserScrolling) return child;
    }
    if (context.windowSizeClass == WindowSizeClass.compact) {
      return super.buildScrollbar(context, child, details);
    }
    final reservesGutter = desktopScrollReservesGutter(context);
    final fullBleed =
        context.getInheritedWidgetOfExactType<DesktopFullBleedScroll>() != null;
    final direction = reservesGutter || fullBleed
        ? desktopPageFrameDirection(context)
        : null;
    return Scrollbar(
      controller: details.controller,
      scrollbarOrientation: switch (direction) {
        TextDirection.ltr => ScrollbarOrientation.right,
        TextDirection.rtl => ScrollbarOrientation.left,
        null => null,
      },
      child: reservesGutter
          ? Padding(
              padding: const EdgeInsetsDirectional.only(
                end: kDesktopScrollbarGutter,
              ).resolve(direction),
              child: child,
            )
          : child,
    );
  }

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.unknown,
  };
}
