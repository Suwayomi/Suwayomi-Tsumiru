// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../account/data/account_providers.dart';
import '../../../local_server/data/local_server_controller.dart';
import '../../widgets/settings_group_card/settings_group_card.dart';

class ServerScreen extends ConsumerWidget {
  const ServerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(settledAccountAccessProvider);
    final canManage = access.allows(Enum$UserPermission.MANAGE_SETTINGS);
    final localServerOn = ref.watch(localServerEnabledProvider);
    const chevron = Icon(FluentIcons.chevron_right_24_regular);

    final topBar = showsMergedTopBar(context);
    final title = Text(context.l10n.server);
    final scaffold = Scaffold(
      appBar: topBar
          ? null
          : AppBar(leading: detailNavigationBackButton(context), title: title),
      body: Center(
        child: ConstrainedBox(
          constraints: settingsPageConstraints(context),
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              if (access.canManageUsers)
                SettingsGroupCard(
                  children: [
                    SettingsGroupRow(
                      icon: FluentIcons.people_24_regular,
                      title: context.l10n.serverUsers,
                      trailing: chevron,
                      onTap: () => const ManageUsersRoute().push(context),
                    ),
                  ],
                ),
              if (access.canManageUsers) const SizedBox(height: 16),
              SettingsGroupCard(
                children: [
                  if (canManage)
                    SettingsGroupRow(
                      icon: FluentIcons.arrow_enter_20_regular,
                      title: context.l10n.serverSignIn,
                      trailing: chevron,
                      onTap: () => const ServerSignInRoute().push(context),
                    ),
                  if (canManage)
                    SettingsGroupRow(
                      icon: FluentIcons.organization_24_regular,
                      title: context.l10n.network,
                      trailing: chevron,
                      onTap: () => const ServerNetworkRoute().push(context),
                    ),
                  if (canManage && !localServerOn)
                    SettingsGroupRow(
                      icon: FluentIcons.window_24_regular,
                      title: context.l10n.webInterface,
                      trailing: chevron,
                      onTap: () =>
                          const ServerWebInterfaceRoute().push(context),
                    ),
                  SettingsGroupRow(
                    icon: FluentIcons.rss_24_regular,
                    title: context.l10n.opds,
                    trailing: chevron,
                    onTap: () => const ServerOpdsRoute().push(context),
                  ),
                  SettingsGroupRow(
                    icon: FluentIcons.image_24_regular,
                    title: context.l10n.images,
                    trailing: chevron,
                    onTap: () => const ServerImagesRoute().push(context),
                  ),
                  if (canManage)
                    SettingsGroupRow(
                      icon: FluentIcons.database_24_regular,
                      title: context.l10n.database,
                      trailing: chevron,
                      onTap: () => const ServerDatabaseRoute().push(context),
                    ),
                ],
              ),
              if (canManage) const SizedBox(height: 16),
              if (canManage)
                SettingsGroupCard(
                  children: [
                    SettingsGroupRow(
                      icon: FluentIcons.receipt_24_regular,
                      title: context.l10n.logs,
                      trailing: chevron,
                      onTap: () => const ServerLogsRoute().push(context),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    return titleTopBarSlot(
      topBar: topBar,
      leading: detailNavigationBackButton(context),
      title: title,
      child: scaffold,
    );
  }
}
