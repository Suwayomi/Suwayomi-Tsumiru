import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/app_sizes.dart';
import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/app_utils.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../../widgets/desktop/desktop_top_bar.dart';
import '../../../widgets/popup_widgets/confirm_action.dart';
import '../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../widgets/web_selection_area.dart';
import '../../settings/widgets/settings_group_card/settings_group_card.dart';
import '../data/account_administration.dart';
import '../data/account_providers.dart';
import '../domain/account_access.dart';
import 'account_admin_dialogs.dart';
import 'account_codes_screen.dart';
import 'account_permission_labels.dart';

class ManageUsersScreen extends HookConsumerWidget {
  const ManageUsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(settledAccountAccessProvider);
    final search = useTextEditingController();
    final query = useState('');
    final cursors = useState<List<int?>>([null]);
    final page = (search: query.value, after: cursors.value.last);
    final users = access.canManageUsers
        ? ref.watch(accountUsersProvider(page))
        : null;
    final deleting = useState(false);
    final deleteSupported =
        ref.watch(accountCreationPermissionsProvider).value?.deleteUser ??
        false;
    final permissionLabels = accountPermissionLabels(context, ref);
    Future<void> refresh() async {
      ref.invalidate(accountUsersProvider);
      if (ref.read(accountCreationPermissionsProvider).hasError) {
        ref.invalidate(accountCreationPermissionsProvider);
      }
      if (access.canManageUsers) {
        await ref.read(accountUsersProvider(page).future);
      }
    }

    final topBar = showsMergedTopBar(context);
    final title = Text(context.l10n.accountPermissionManageUsers);
    final scaffold = Scaffold(
      appBar: topBar
          ? null
          : AppBar(leading: detailNavigationBackButton(context), title: title),
      body: WebSelectionArea(
        child: !access.canManageUsers
            ? Center(child: Text(context.l10n.accountSettingsUnavailable))
            : Center(
                child: ConstrainedBox(
                  constraints: settingsPageConstraints(context),
                  child: Column(
                    children: [
                      Padding(
                        padding: settingsPagePadding(
                          context,
                          KEdgeInsets.a16.size,
                        )!,
                        child: TextField(
                          controller: search,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            labelText: context.l10n.accountSearchUsers,
                            suffixIcon: IconButton(
                              tooltip: context.l10n.search,
                              icon: const Icon(FluentIcons.search_24_regular),
                              onPressed: () {
                                cursors.value = [null];
                                query.value = search.text.trim();
                              },
                            ),
                          ),
                          onSubmitted: (value) {
                            cursors.value = [null];
                            query.value = value.trim();
                          },
                        ),
                      ),
                      Padding(
                        padding:
                            settingsPagePadding(context) ?? EdgeInsets.zero,
                        child: SettingsGroupCard(
                          children: [
                            SettingsGroupRow(
                              icon: FluentIcons.person_add_24_regular,
                              title: context.l10n.accountCreateUser,
                              onTap: () async {
                                await showDialog<void>(
                                  context: context,
                                  builder: (_) => const CreateAccountDialog(),
                                  animationStyle: context.motionStyle,
                                );
                                if (context.mounted) {
                                  ref.invalidate(accountUsersProvider);
                                }
                              },
                            ),
                            SettingsGroupRow(
                              icon: FluentIcons.key_24_regular,
                              title: context.l10n.accountIssueRegistrationCode,
                              onTap: () => issueAccountCode(context, ref),
                            ),
                            SettingsGroupRow(
                              icon: FluentIcons.key_multiple_24_regular,
                              title: context.l10n.accountCodes,
                              onTap: () =>
                                  const AccountCodesRoute().push<void>(context),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: users!.showUiWhenData(
                          context,
                          (data) => RefreshIndicator(
                            onRefresh: refresh,
                            child: ListView(
                              padding: settingsPagePadding(context),
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                SettingsGroupCard(
                                  children: [
                                    if (data.nodes.isEmpty)
                                      ListTile(
                                        title: Text(
                                          context.l10n.accountNoUsers,
                                        ),
                                      )
                                    else
                                      ...data.nodes.map((user) {
                                        Future<void> editUser() async {
                                          await showDialog<void>(
                                            context: context,
                                            builder: (_) => EditAccountDialog(
                                              user: user,
                                            ),
                                            animationStyle:
                                                context.motionStyle,
                                          );
                                          if (context.mounted) {
                                            ref.invalidate(
                                              accountUsersProvider,
                                            );
                                          }
                                        }

                                        Future<void> deleteUser() async {
                                          final confirmed =
                                              await confirmAction(
                                                context,
                                                title: context.l10n
                                                    .accountDeleteTitle(
                                                      user.username,
                                                    ),
                                                message: context
                                                    .l10n
                                                    .accountDeleteMessage,
                                                action: context.l10n.delete,
                                              );
                                          if (!confirmed ||
                                              !context.mounted) {
                                            return;
                                          }
                                          deleting.value = true;
                                          try {
                                            final deleted =
                                                await AppUtils.guard(
                                                  () async {
                                                    await ref
                                                        .read(
                                                          accountRepositoryProvider,
                                                        )
                                                        .deleteAccount(user.id);
                                                    return true;
                                                  },
                                                  ref.read(toastProvider),
                                                );
                                            if (!context.mounted) return;
                                            ref.invalidate(
                                              accountUsersProvider,
                                            );
                                            if (deleted == true &&
                                                data.nodes.length == 1 &&
                                                cursors.value.length > 1) {
                                              cursors.value = cursors.value
                                                  .sublist(
                                                    0,
                                                    cursors.value.length - 1,
                                                  );
                                            }
                                          } finally {
                                            if (context.mounted) {
                                              deleting.value = false;
                                            }
                                          }
                                        }

                                        final canDelete =
                                            deleteSupported &&
                                            user.id != 1 &&
                                            user.id != access.user?.id &&
                                            (!user.roles.contains(
                                                  Enum$UserRole.ADMIN,
                                                ) ||
                                                access.canEditRoles);
                                        final editButton = IconButton(
                                          tooltip: context.l10n.edit,
                                          icon: const Icon(
                                            FluentIcons.edit_24_regular,
                                          ),
                                          onPressed: editUser,
                                        );
                                        return ListTile(
                                          title: Text(user.username),
                                          subtitle: Text(
                                            '${user.roles.map((role) => switch (role) {
                                              Enum$UserRole.ADMIN => context.l10n.accountRoleAdmin,
                                              Enum$UserRole.USER => context.l10n.accountRoleUser,
                                              Enum$UserRole.VISITOR => context.l10n.accountRoleVisitor,
                                              Enum$UserRole.$unknown => context.l10n.accountRoleUnknown,
                                            }).join(', ')} · ${context.l10n.accountPermissionsSummary(permissionLabels.keys.where(AccountAccess(capability: AccountCapability.supported, user: user).allows).length, permissionLabels.length)}',
                                          ),
                                          trailing: deleteSupported
                                              ? Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    editButton,
                                                    Visibility(
                                                      visible: canDelete,
                                                      maintainSize: true,
                                                      maintainAnimation: true,
                                                      maintainState: true,
                                                      child: IconButton(
                                                        tooltip: canDelete
                                                            ? context.l10n.delete
                                                            : null,
                                                        icon: const Icon(
                                                          FluentIcons
                                                              .delete_24_regular,
                                                        ),
                                                        onPressed:
                                                            canDelete &&
                                                                !deleting.value
                                                            ? deleteUser
                                                            : null,
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : editButton,
                                          onTap: editUser,
                                        );
                                      }),
                                  ],
                                ),
                                if (cursors.value.length > 1 ||
                                    (data.pageInfo.hasNextPage &&
                                        data.pageInfo.endCursor != null))
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      if (cursors.value.length > 1)
                                        TextButton(
                                          onPressed: () => cursors.value =
                                              cursors.value.sublist(
                                                0,
                                                cursors.value.length - 1,
                                              ),
                                          child: Text(
                                            context.l10n.accountPreviousPage,
                                          ),
                                        ),
                                      if (data.pageInfo.hasNextPage &&
                                          data.pageInfo.endCursor != null)
                                        TextButton(
                                          onPressed: () => cursors.value = [
                                            ...cursors.value,
                                            data.pageInfo.endCursor,
                                          ],
                                          child: Text(context.l10n.next),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          refresh: () =>
                              ref.invalidate(accountUsersProvider(page)),
                        ),
                      ),
                    ],
                  ),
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
