// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pub_semver/pub_semver.dart';

import '../../constants/app_constants.dart';
import '../../constants/app_distribution.dart';
import '../../constants/db_keys.dart';
import '../../constants/enum.dart';
import '../../features/about/data/about_repository.dart';
import '../../features/about/data/app_update.dart';
import '../../features/about/data/hosted_web_update.dart';
import '../../features/about/data/macos_app_updater.dart';
import '../../features/about/data/web_update_browser.dart';
import '../../features/about/presentation/about/controllers/about_controller.dart';
import '../../features/about/presentation/about/widget/app_update_dialog.dart';
import '../../features/about/presentation/about/widget/update_alert_checker.dart';
import '../../features/account/data/account_providers.dart';
import '../../features/auth/data/auth_state.dart';
import '../../features/auth/presentation/basic_auth_deprecation.dart';
import '../../features/library/presentation/library/controller/library_controller.dart';
import '../../features/local_server/data/local_server_controller.dart';
import '../../features/manga_book/data/updates/updates_repository.dart';
import '../../features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import '../../features/offline/data/account_storage_recovery_state.dart';
import '../../features/offline/data/server_reachability.dart';
import '../../features/offline/presentation/account_storage_recovery_banner.dart';
import '../../features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../../features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import '../../features/settings/presentation/general/widgets/start_screen_tile.dart';
import '../../global_providers/global_providers.dart';
import '../../graphql/__generated__/schema.graphql.dart';
import '../../utils/extensions/custom_extensions.dart';
import '../../utils/misc/toast/toast.dart';
import '../../utils/network/first_screen_load.dart';
import '../desktop/desktop_page_frame.dart';
import '../desktop/desktop_top_bar.dart';
import '../popup_widgets/confirm_action.dart';
import '../side_inset_safe_area.dart';
import 'big_screen_navigation_bar.dart';
import 'incognito_banner.dart';
import 'small_screen_navigation_bar.dart';
import 'update_banner_state.dart';
import 'update_progress_banner.dart';

class NavigationShellScreen extends HookConsumerWidget {
  const NavigationShellScreen({super.key, required this.child});
  final StatefulNavigationShell child;

  Future<void> checkForUpdate({
    required String? title,
    required BuildContext context,
    required WidgetRef ref,
    required Future<AsyncValue<AppUpdateInfo?>> Function() updateCallback,
    required Toast? toast,
  }) async {
    final AsyncValue<AppUpdateInfo?> versionResult = await updateCallback();
    toast?.close();
    if (!context.mounted) return;
    versionResult.whenOrNull(
      data: (update) {
        if (update == null) return;
        final version = update.version;
        final dismissed = ref.read(dismissedUpdateVersionProvider);
        if (dismissed != null && dismissed.isNotEmpty) {
          Version? skipped;
          try {
            skipped = Version.parse(dismissed);
          } catch (_) {
            skipped = null;
          }
          if (skipped != null && version.compareTo(skipped) <= 0) return;
        }
        appUpdateDialog(
          title: title ?? kAppName,
          newRelease: "v${version.canonicalizedVersion}",
          context: context,
          toast: toast,
          appUpdate: update,
          onSkipChanged: (skip) => ref
              .read(dismissedUpdateVersionProvider.notifier)
              .update(skip ? version.canonicalizedVersion : ''),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverHosted = ref.watch(hostedWebProvider);
    final canManage = ref.watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.MANAGE_SETTINGS);
    final localServerEnabled = ref.watch(localServerEnabledProvider);
    final localServerRunning = ref.watch(
      localServerStateProvider.select((state) => state.isRunning),
    );
    final updateCheckReady = !localServerEnabled || localServerRunning;
    useEffect(() {
      if (!updateCheckReady) return null;
      final checker = UpdateAlertChecker(
        context, ProviderScope.containerOf(context, listen: false),
      );
      Future.microtask(checker.start);
      return checker.dispose;
    }, [serverHosted, canManage, updateCheckReady]);
    useEffect(() {
      Future.microtask(() async {
        final prefs = ref.read(sharedPreferencesProvider);
        if (prefs.getBool(DBKeys.einkOffer.name) != true) return;
        if (ref.read(eInkModeProvider) == true) {
          await prefs.setBool(DBKeys.einkOffer.name, false);
          return;
        }
        if (!context.mounted) return;
        final confirmed = await confirmAction(
          context,
          title: context.l10n.einkOfferTitle,
          message: context.l10n.einkOfferMessage,
          action: context.l10n.einkOfferTurnOn,
        );
        if (!context.mounted) return;
        await prefs.setBool(DBKeys.einkOffer.name, false);
        if (confirmed) {
          await ref.read(eInkModeProvider.notifier).turnOn();
        }
      });
      return null;
    }, const []);
    final messenger = serverHosted ? ScaffoldMessenger.maybeOf(context) : null;
    useEffect(() {
      if (!serverHosted) {
        if (isGooglePlayBuild) return null;
        if (ref.read(macOSAppUpdaterProvider).isAvailable) return null;
        if (!ref.read(checkForUpdatesOnLaunchProvider).ifNull(true)) {
          return null;
        }
        Future.microtask(() async {
          if (!context.mounted) return;
          await checkForUpdate(
            title: ref.read(packageInfoProvider).appName,
            context: context,
            ref: ref,
            updateCallback: ref.read(aboutRepositoryProvider).checkUpdate,
            toast: ref.read(toastProvider),
          );
        });
        return null;
      }

      // Widget subscriptions pause when About or Settings covers this shell.
      final container = ProviderScope.containerOf(context, listen: false);
      ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
      banner;
      bool active = true;
      final reloadSubscription = container.listen(
        webBuildReloadRequiredProvider,
        (previous, required) {
          if (!required || banner != null || messenger == null) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (active && context.mounted && banner == null) {
              banner = messenger.showMaterialBanner(
                webBuildReloadBanner(context),
              );
            }
          });
          WidgetsBinding.instance.ensureVisualUpdate();
        },
        fireImmediately: true,
      );
      void checkInstalledBuild() {
        container.read(webBuildReloadRequiredProvider.notifier).check();
      }

      checkInstalledBuild();
      final removeListeners = listenForWebUpdate(checkInstalledBuild);
      return () {
        active = false;
        removeListeners();
        reloadSubscription.close();
        if (messenger != null && messenger.mounted) banner?.close();
      };
    }, [serverHosted, messenger]);
    useEffect(() {
      Future.microtask(() {
        if (context.mounted) {
          maybeShowBasicAuthDeprecation(context: context, ref: ref);
        }
      });
      return null;
    }, const []);

    final backgroundedAt = useRef<DateTime?>(null);
    useOnAppLifecycleStateChange((_, current) {
      if (current == AppLifecycleState.paused ||
          current == AppLifecycleState.hidden) {
        backgroundedAt.value ??= DateTime.now();
        return;
      }
      if (current != AppLifecycleState.resumed) return;
      final since = backgroundedAt.value;
      backgroundedAt.value = null;
      if (shouldRefreshLibraryOnResume(
        backgroundedAt: since,
        now: DateTime.now(),
        offline:
            ref.read(viewOfflineNowProvider) ||
            ref.read(serverUnreachableProvider),
        needsReauth: ref.read(needsReauthProvider),
      )) {
        ref.invalidate(updatesNewChapterCountProvider);
      }
    });
    // The launch work no screen shows waits for a displayed screen's answer.
    final firstScreen = ref.watch(firstScreenLoadProvider);
    useEffect(() {
      for (final screen in StartScreen.values) {
        if (screen.branchIndex == child.currentIndex) firstScreen.shown(screen);
      }
      return null;
    }, [firstScreen, child.currentIndex]);
    final updatesBranch = StartScreen.updates.branchIndex;
    final previousBranch = useRef<int?>(null);
    useEffect(() {
      final previous = previousBranch.value;
      final isUpdates = child.currentIndex == updatesBranch;
      previousBranch.value = child.currentIndex;
      if (previous != null && (previous == updatesBranch) == isUpdates) {
        return null;
      }
      if (isUpdates || previous == null) {
        Future.microtask(() {
          if (context.mounted) {
            ref.read(updatesTabSelectedProvider.notifier).set(isUpdates);
          }
        });
        return null;
      }
      Future.microtask(() async {
        if (!context.mounted) return;
        if (!ref.read(viewOfflineNowProvider) &&
            !ref.read(serverUnreachableProvider) &&
            !ref.read(needsReauthProvider) &&
            !(ref.read(updateRunningSocketProvider).value ?? false)) {
          await ref
              .read(newChapterBadgeRepositoryProvider)
              .markSeen()
              .catchError((_) {});
        }
        if (!context.mounted || previousBranch.value == updatesBranch) return;
        ref.read(updatesTabSelectedProvider.notifier).set(false);
      });
      return null;
    }, [child.currentIndex]);

    // goBranch builds no back stack; Back from a non-home root must select the start screen.
    final homeBranch =
        (ref.watch(startScreenProvider) ?? StartScreen.library).branchIndex;
    void switchTo(int branch) {
      child.goBranch(branch, initialLocation: branch == child.currentIndex);
    }

    // Use body context after Scaffold consumes keyboard insets; the banner already reserves the status bar.
    final updateBannerVisible = ref.watch(updateBannerVisibleProvider);
    final bannerVisible =
        updateBannerVisible ||
        ref.watch(accountStorageRecoveryProvider) != null;
    final content = bannerVisible
        ? Builder(
            builder: (context) => MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          )
        : child;

    final Widget scaffold;
    if (context.windowSizeClass >= WindowSizeClass.medium) {
      scaffold = Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        // Without a bottom bar, protect rail/content from system navigation controls and cutouts.
        child: SafeArea(
          child: Column(
            children: [
              if (showsMergedTopBar(context)) const DesktopTopBar(),
              // Move the keyed body across breakpoints without remounting scroll, focus or drafts.
              Expanded(
                key: const ValueKey('shellBody'),
                child: Row(
                  textDirection: effectiveNavigationRowDirection(
                    ref.watch(navigationSideProvider) ?? NavigationSide.system,
                  ),
                  children: [
                    BigScreenNavigationBar(
                      selectedIndex: child.currentIndex,
                      onDestinationSelected: switchTo,
                    ),
                    // Root Scaffold for banners and snackbars: beside the rail, below the top bar.
                    Expanded(
                      child: Scaffold(
                        body: Column(
                          children: [
                            const UpdateProgressBanner(),
                            AccountStorageRecoveryBanner(
                              insetTop: !updateBannerVisible,
                            ),
                            Expanded(
                              child: DesktopPageFrame(
                                wrapsNavigator: true,
                                child: content,
                              ),
                            ),
                            const IncognitoBanner(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final inSideColumn = SideColumnSlot.maybeOf(context) != null;
      scaffold = Scaffold(
        body: Column(
          children: [
            const UpdateProgressBanner(),
            AccountStorageRecoveryBanner(insetTop: !updateBannerVisible),
            Expanded(child: content),
            const IncognitoBanner(),
            if (inSideColumn)
              SideColumnPortal(
                child: BigScreenNavigationBar(
                  selectedIndex: child.currentIndex,
                  onDestinationSelected: switchTo,
                  inSideColumn: true,
                ),
              ),
          ],
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        bottomNavigationBar: inSideColumn
            ? null
            : SmallScreenNavigationBar(
                selectedIndex: child.currentIndex,
                onDestinationSelected: switchTo,
              ),
      );
    }

    // go_router 14.x skips shell PopScope at branch roots; intercept the manifest-enabled legacy Back path.
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (child.currentIndex != homeBranch &&
            !GoRouter.of(context).canPop()) {
          child.goBranch(homeBranch);
          return true; // handled — do not exit
        }
        return false;
      },
      child: scaffold,
    );
  }
}
