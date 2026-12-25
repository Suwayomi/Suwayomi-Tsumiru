import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/app_utils.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../../widgets/custom_circular_progress_indicator.dart';
import '../../../widgets/desktop/desktop_top_bar.dart';
import '../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../settings/widgets/settings_group_card/settings_group_card.dart';
import '../data/account_administration.dart';
import '../data/account_providers.dart';
import 'account_permission_labels.dart';

String accountCodeExpiry(BuildContext context, String seconds) =>
    context.l10n.accountCodeExpires(
      DateFormat.yMd().add_jm().format(
        DateTime.fromMillisecondsSinceEpoch(
          int.parse(seconds) * 1000,
        ).toLocal(),
      ),
    );

Future<void> issueAccountCode(
  BuildContext context,
  WidgetRef ref, {
  int? userId,
}) async {
  List<Enum$UserPermission>? permissions;
  if (userId == null) {
    final capability = await AppUtils.guard(
      () => ref.read(accountCreationPermissionsProvider.future),
      ref.read(toastProvider),
    );
    if (capability == null || !context.mounted) return;
    if (capability.registration) {
      final selected =
          await showDialog<({List<Enum$UserPermission>? permissions})>(
            context: context,
            builder: (_) => const RegistrationCodePermissionsDialog(),
            animationStyle: context.motionStyle,
          );
      if (selected == null || !context.mounted) return;
      permissions = selected.permissions;
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        IssuedAccountCodeDialog(userId: userId, permissions: permissions),
    animationStyle: context.motionStyle,
  );
  if (context.mounted) {
    ref.invalidate(accountCodesProvider);
    ref.invalidate(accountCodePermissionsProvider);
  }
}

class RegistrationCodePermissionsDialog extends HookWidget {
  const RegistrationCodePermissionsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final permissions = useState<Set<Enum$UserPermission>?>(null);
    return AlertDialog(
      scrollable: true,
      title: Text(context.l10n.accountIssueRegistrationCode),
      content: AccountPermissionPicker(
        permissions: permissions.value ?? defaultAccountPermissions,
        onChanged: (value) => permissions.value = value,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, (
            permissions: permissions.value?.toList(),
          )),
          child: Text(context.l10n.accountIssueRegistrationCode),
        ),
      ],
    );
  }
}

class IssuedAccountCodeDialog extends HookConsumerWidget {
  const IssuedAccountCodeDialog({super.key, this.userId, this.permissions});
  final int? userId;
  final List<Enum$UserPermission>? permissions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admitted = ref.watch(settledAccountAccessProvider).canManageUsers;
    final future = useMemoized(() async {
      final repository = ref.read(accountRepositoryProvider);
      if (userId == null) {
        final result = await repository.createRegistrationCode(
          permissions == null
              ? Input$CreateRegistrationCodeInput()
              : Input$CreateRegistrationCodeInput(permissions: permissions),
        );
        if (result == null) {
          throw StateError('Missing registration code response');
        }
        return (code: result.code, expiresAt: result.expiresAt);
      }
      final result = await repository.createRecoveryCode(
        Input$CreateRecoveryCodeInput(userId: userId!),
      );
      if (result == null) throw StateError('Missing recovery code response');
      return (code: result.code, expiresAt: result.expiresAt);
    });
    final result = useFuture(future);
    final busy = result.connectionState != ConnectionState.done;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(
          userId == null
              ? context.l10n.accountRegistrationCode
              : context.l10n.accountRecoveryCode,
        ),
        content: !admitted
            ? Text(context.l10n.accountSettingsUnavailable)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy) const BusyLinearProgressIndicator(),
                  if (result.hasError) Text(result.error.toString()),
                  if (result.hasData) ...[
                    Text(context.l10n.accountCodeShownOnce),
                    SelectableText(result.data!.code),
                    Text(accountCodeExpiry(context, result.data!.expiresAt)),
                  ],
                ],
              ),
        actions: [
          if (admitted && result.hasData)
            TextButton(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: result.data!.code)),
              child: Text(context.l10n.copyToClipboard),
            ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(context.l10n.close),
          ),
        ],
      ),
    );
  }
}

class AccountCodesScreen extends HookConsumerWidget {
  const AccountCodesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admitted = ref.watch(settledAccountAccessProvider).canManageUsers;
    final busy = useState(false);
    final codes = admitted ? ref.watch(accountCodesProvider) : null;
    final codePermissions = admitted
        ? ref.watch(accountCodePermissionsProvider).value
        : null;
    final topBar = showsMergedTopBar(context);
    final title = Text(context.l10n.accountCodes);
    final scaffold = Scaffold(
      appBar: topBar
          ? null
          : AppBar(leading: detailNavigationBackButton(context), title: title),
      body: !admitted
          ? Center(child: Text(context.l10n.accountSettingsUnavailable))
          : Center(
              child: ConstrainedBox(
                constraints: settingsPageConstraints(context),
                child: Column(
                  children: [
                    Padding(
                      padding: settingsPagePadding(
                        context,
                        const EdgeInsets.only(top: 16),
                      )!,
                      child: SettingsGroupCard(
                        children: [
                          ListTile(
                            leading: Icon(
                              FluentIcons.add_24_regular,
                              color: context.theme.colorScheme.onSurfaceVariant,
                            ),
                            title: Text(
                              context.l10n.accountIssueRegistrationCode,
                            ),
                            onTap: busy.value
                                ? null
                                : () => issueAccountCode(context, ref),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (busy.value) const BusyLinearProgressIndicator(),
                    Expanded(
                      child: codes!.showUiWhenData(
                        context,
                        (data) => ListView(
                          padding: settingsPagePadding(context),
                          children: [
                            SettingsGroupCard(
                              children: [
                                if (data.isEmpty)
                                  ListTile(
                                    title: Text(context.l10n.accountNoCodes),
                                  )
                                else
                                  for (final code in data)
                                    ListTile(
                                      title: Text(
                                        code.purpose ==
                                                Enum$UserCodePurpose.RECOVERY
                                            ? context.l10n.accountRecoveryCode
                                            : context
                                                  .l10n
                                                  .accountRegistrationCode,
                                      ),
                                      subtitle: Text(
                                        [
                                          if (code.user != null)
                                            code.user!.username,
                                          if (code.createdBy.username.isNotBlank)
                                            context.l10n.accountCodeIssuedBy(
                                              code.createdBy.username,
                                            ),
                                          accountCodeExpiry(
                                            context,
                                            code.expiresAt,
                                          ),
                                          if (codePermissions?[code.id]
                                              case final permissions?)
                                            permissions.isEmpty
                                                ? context.l10n.none
                                                : accountPermissionLabels(
                                                        context,
                                                        ref,
                                                      ).entries
                                                      .where(
                                                        (entry) => permissions
                                                            .contains(
                                                              entry.key,
                                                            ),
                                                      )
                                                      .map(
                                                        (entry) => entry.value,
                                                      )
                                                      .join(', '),
                                        ].join('\n'),
                                      ),
                                      trailing: TextButton(
                                        onPressed: busy.value
                                            ? null
                                            : () async {
                                                final confirmed = await showDialog<bool>(
                                                  context: context,
                                                  builder: (context) => AlertDialog(
                                                    title: Text(
                                                      context
                                                          .l10n
                                                          .accountRevokeCode,
                                                    ),
                                                    content: Text(
                                                      context
                                                          .l10n
                                                          .accountRevokeCodeConfirmation,
                                                    ),
                                                    actions: [
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                              context,
                                                            ),
                                                        child: Text(
                                                          context.l10n.cancel,
                                                        ),
                                                      ),
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                              context,
                                                              true,
                                                            ),
                                                        child: Text(
                                                          context
                                                              .l10n
                                                              .accountRevokeCode,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  animationStyle:
                                                      context.motionStyle,
                                                );
                                                if (confirmed != true ||
                                                    !context.mounted) {
                                                  return;
                                                }
                                                busy.value = true;
                                                try {
                                                  await AppUtils.guard(
                                                    () => ref
                                                        .read(
                                                          accountRepositoryProvider,
                                                        )
                                                        .revokeCode(
                                                          Input$RevokeUserCodeInput(
                                                            id: code.id,
                                                          ),
                                                        ),
                                                    ref.read(toastProvider),
                                                  );
                                                  if (context.mounted) {
                                                    ref.invalidate(
                                                      accountCodesProvider,
                                                    );
                                                    ref.invalidate(
                                                      accountCodePermissionsProvider,
                                                    );
                                                  }
                                                } finally {
                                                  if (context.mounted) {
                                                    busy.value = false;
                                                  }
                                                }
                                              },
                                        child: Text(
                                          context.l10n.accountRevokeCode,
                                        ),
                                      ),
                                    ),
                              ],
                            ),
                          ],
                        ),
                        refresh: () => ref.invalidate(accountCodesProvider),
                      ),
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
