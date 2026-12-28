// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/enum.dart';
import '../../../../constants/navigation_bar_data.dart';
import '../../../../constants/urls.dart';
import '../../../../global_providers/global_providers.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/launch_url_in_web.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/platform/web_auth_mode.dart';
import '../../../../widgets/compact_switch.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/tsumiru_logo.dart';
import '../../../../widgets/web_get_apps.dart';
import '../../../../widgets/web_selection_area.dart';
import '../../../account/data/account_providers.dart';
import '../../../account/presentation/sign_out_action.dart';
import '../../../auth/data/auth_session_status.dart';
import '../../../auth/data/auth_state.dart';
import '../../../quick_open/presentation/unified_search/desktop_search_field.dart';
import '../../../quick_open/presentation/unified_search/phone_search_view.dart';
import '../../../quick_open/presentation/unified_search/unified_search_providers.dart';
import '../../widgets/settings_group_card/settings_group_card.dart';
import '../appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import '../connection/connection_status.dart';
import '../general/widgets/start_screen_tile.dart';
import '../incognito/incognito_mode.dart';
import '../library/widgets/persistent_search_bar/persistent_search_bar.dart';
import '../server/widget/client/server_port_tile/server_port_tile.dart';
import '../server/widget/client/server_url_tile/server_url_tile.dart';

class MoreScreen extends HookConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authType = ref.watch(authTypeKeyProvider);
    final account = ref.watch(currentAccountProvider);
    final showAccount = ref.watch(showAccountEntryProvider);
    final hasStoredCredentials = ref.watch(hasStoredCredentialsProvider);
    final incognito = ref.watch(incognitoModeProvider);
    final showNavUpdates = ref.watch(showNavUpdatesProvider).ifNull(true);
    final showNavHistory = ref.watch(showNavHistoryProvider).ifNull();
    final showNavDownloads = ref.watch(showNavDownloadsProvider).ifNull(true);
    final historyInCompactNav = NavigationBarData.isHistoryInCompactNav(
      showUpdates: showNavUpdates,
      showHistory: showNavHistory,
      showDownloads: showNavDownloads,
    );
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    final persistentBox =
        phone && ref.watch(libraryPersistentSearchBarProvider).ifNull();
    final desktopExpanded =
        context.usesDesktopShell &&
        context.windowSizeClass >= WindowSizeClass.expanded;
    useEffect(() {
      if (!desktopExpanded) return null;
      void enforceStartScreen() {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted ||
              context.location != const MoreRoute().location) {
            return;
          }
          GoRouter.of(context).go(
            startScreenLocation(
              ref.read(startScreenProvider) ?? StartScreen.library,
            ),
          );
        });
      }

      final routerDelegate = GoRouter.of(context).routerDelegate;
      enforceStartScreen();
      routerDelegate.addListener(enforceStartScreen);
      return () => routerDelegate.removeListener(enforceStartScreen);
    }, [desktopExpanded]);
    final topBar = showsMergedTopBar(context);
    final isWeb = ref.watch(isWebProvider);
    final showMediumWebAppsCard =
        isWeb &&
        context.usesDesktopShell &&
        context.windowSizeClass < WindowSizeClass.expanded;
    final search = DesktopSearchField(
      query: ref.watch(unifiedSearchQueryProvider),
      onChanged: (value) =>
          ref.read(unifiedSearchQueryProvider.notifier).state = value,
      onNavigate: () =>
          ref.read(unifiedSearchQueryProvider.notifier).state = '',
    );

    Widget accountSection() {
      final host = formatServerHost(
        ref.watch(serverUrlProvider),
        ref.watch(serverPortProvider),
        ref.watch(serverPortToggleProvider).ifNull(),
      );
      final statusLabel = switch (connectionAuthStatus(
        ref.watch(authTypeKeyProvider),
        ref.watch(needsReauthProvider) ||
            ((authType ?? AuthType.none) != AuthType.none &&
                !ref.watch(hasStoredCredentialsProvider)),
      )) {
        ConnectionAuthStatus.signedIn => context.l10n.connectionAuthSignedIn,
        ConnectionAuthStatus.noAuth => context.l10n.connectionAuthNone,
        ConnectionAuthStatus.signInNeeded =>
          context.l10n.connectionAuthSignInNeeded,
      };
      const chevron = Icon(FluentIcons.chevron_right_24_regular);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsGroupHeading(
            label: context.l10n.accountTitle,
            first: context.usesDesktopShell,
          ),
          SettingsGroupCard(
            children: [
              if (showAccount)
                SettingsGroupRow(
                  icon: FluentIcons.person_24_regular,
                  title: account?.username ?? context.l10n.accountTitle,
                  subtitle: host.isEmpty ? null : host,
                  trailing: chevron,
                  onTap: () => const ConnectionRoute().push(context),
                )
              else
                SettingsGroupRow(
                  icon: FluentIcons.server_24_regular,
                  title: host.isEmpty ? context.l10n.connection : host,
                  subtitle: statusLabel,
                  trailing: chevron,
                  onTap: () => const ConnectionRoute().push(context),
                ),
              if (showAccount && hasStoredCredentials)
                ListTile(
                  leading: Icon(
                    FluentIcons.sign_out_24_regular,
                    color: context.theme.colorScheme.error,
                  ),
                  title: Text(
                    context.l10n.accountSignOut,
                    style: TextStyle(color: context.theme.colorScheme.error),
                  ),
                  onTap: () => confirmAndSignOutAccount(context, ref),
                ),
            ],
          ),
        ],
      );
    }

    final scaffold = Scaffold(
      appBar: topBar
          ? null
          : AppBar(
              title: context.usesDesktopShell
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: search,
                      ),
                    )
                  : Text(context.l10n.more),
              bottom: persistentBox
                  ? const PhoneSearchBoxBottom(origin: PhoneSearchOrigin.plain)
                  : null,
              actions: [
                if (phone && !persistentBox)
                  const PhoneSearchEntry(origin: PhoneSearchOrigin.plain),
              ],
            ),
      body: WebSelectionArea(
        child: Center(
          child: ConstrainedBox(
            constraints: settingsPageConstraints(context),
            child: ListView(
              children: [
                if (!context.usesDesktopShell) ...[
                  TsumiruLogo(size: context.height * .2),
                  if (isWeb) const WebGetAppsMorePill(),
                ],
                if (showMediumWebAppsCard) ...[
                  const SizedBox(height: 8),
                  SettingsGroupCard(
                    children: [
                      SettingsGroupRow(
                        icon: FluentIcons.phone_laptop_20_regular,
                        title: context.l10n.getTsumiruApps,
                        trailing: const Icon(
                          FluentIcons.chevron_right_24_regular,
                        ),
                        onTap: () => showWebGetAppsSheet(context),
                      ),
                    ],
                  ),
                ],
                accountSection(),
                SettingsGroupHeading(label: context.l10n.library),
                SettingsGroupCard(
                  children: [
                    SettingsGroupRow(
                      icon: FluentIcons.incognito_24_regular,
                      title: context.l10n.incognitoMode,
                      subtitle: context.l10n.incognitoModeDescription,
                      trailing: CompactSwitch(
                        value: incognito,
                        onChanged: (value) =>
                            ref.read(incognitoModeProvider.notifier).set(value),
                      ),
                      onTap: () => ref
                          .read(incognitoModeProvider.notifier)
                          .set(!incognito),
                    ),
                    SettingsGroupRow(
                      icon: FluentIcons.tag_24_regular,
                      title: context.l10n.categories,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () => const EditCategoriesRoute().push(context),
                    ),
                    if (!context.usesDesktopShell && !showNavUpdates)
                      SettingsGroupRow(
                        icon: FluentIcons.news_24_regular,
                        title: context.l10n.updates,
                        trailing: const Icon(
                          FluentIcons.chevron_right_24_regular,
                        ),
                        onTap: () => const MoreUpdatesRoute().push(context),
                      ),
                    if (context.usesDesktopShell || !historyInCompactNav)
                      SettingsGroupRow(
                        icon: FluentIcons.history_24_regular,
                        title: context.l10n.history,
                        trailing: const Icon(
                          FluentIcons.chevron_right_24_regular,
                        ),
                        onTap: () => const HistoryRoute().push(context),
                      ),
                    if (!context.usesDesktopShell && !showNavDownloads)
                      SettingsGroupRow(
                        icon: FluentIcons.arrow_download_24_regular,
                        title: context.l10n.downloads,
                        trailing: const Icon(
                          FluentIcons.chevron_right_24_regular,
                        ),
                        onTap: () => const MoreDownloadsRoute().push(context),
                      ),
                    SettingsGroupRow(
                      icon: FluentIcons.arrow_counterclockwise_24_regular,
                      title: context.l10n.backup,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () => const BackupRoute().push(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SettingsGroupCard(
                  children: [
                    SettingsGroupRow(
                      icon: FluentIcons.color_24_regular,
                      title: context.l10n.appearance,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () =>
                          const AppearanceSettingsRoute().push(context),
                    ),
                    SettingsGroupRow(
                      icon: FluentIcons.settings_24_regular,
                      title: context.l10n.settings,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () => const SettingsRoute().push(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SettingsGroupCard(
                  children: [
                    SettingsGroupRow(
                      icon: FluentIcons.info_24_regular,
                      title: context.l10n.about,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () => const AboutRoute().push(context),
                    ),
                    SettingsGroupRow(
                      icon: FluentIcons.question_circle_24_regular,
                      title: context.l10n.help,
                      trailing: const Icon(FluentIcons.chevron_right_24_regular),
                      onTap: () => launchUrlInWeb(
                        context,
                        AppUrls.tachideskHelp.url,
                        ref.read(toastProvider),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
    return topBar
        ? TopBarSlot(
            content: desktopSearchSlotContent(
              search: search,
              actions: const [],
            ),
            minWidth: searchTopBarSlotMinWidth(0),
            child: scaffold,
          )
        : scaffold;
  }
}
