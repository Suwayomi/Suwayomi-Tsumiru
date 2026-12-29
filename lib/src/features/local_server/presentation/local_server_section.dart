// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../../../widgets/compact_switch.dart';
import '../../../widgets/popup_widgets/confirm_action.dart';
import '../../settings/presentation/connection/prompt_sign_in.dart';
import '../../settings/search/settings_search_registry.dart';
import '../../settings/widgets/settings_group_card/settings_group_card.dart';
import '../data/local_server_controller.dart';
import '../data/local_server_paths.dart';
import '../domain/local_server_state.dart';
import 'local_server_dialogs.dart';

class LocalServerSection extends HookConsumerWidget {
  const LocalServerSection({super.key, this.first = true});

  final bool first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktopPlatform) return const SizedBox.shrink();
    final controller = ref.watch(localServerControllerProvider);
    final enabled = ref.watch(localServerEnabledProvider);
    final state = ref.watch(localServerStateProvider);
    final authType = ref.watch(authTypeKeyProvider);
    final checkingUpdate = useState(false);
    final toast = ref.read(toastProvider);
    final customDir = controller.customDataDir;
    final folderLabel = customDir == null
        ? context.l10n.localServerDataFolderDefault
        : friendlyDataDirLabel(
            customDir,
            savedDisplayName: controller.customDataDirDisplay,
          );
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsGroupHeading(
          label: context.l10n.localServerSectionTitle,
          first: first,
        ),
        SettingsGroupCard(
          children: [
            SettingsHighlightTarget(
              id: 'localServerHost',
              child: CompactSwitchListTile(
                controlAffinity: ListTileControlAffinity.trailing,
                title: Text(context.l10n.localServerHostToggle),
                subtitle: Text(context.l10n.localServerHostSubtitle),
                value: enabled,
                onChanged: (value) async {
                  stayOnConnectionAfterIdentityChange();
                  await controller.setEnabled(value);
                },
              ),
            ),
            if (enabled) ...[
              ListTile(
                leading: Icon(
                  state.phase == LocalServerPhase.error
                      ? FluentIcons.error_circle_24_regular
                      : state.isRunning
                      ? FluentIcons.checkmark_circle_24_regular
                      : FluentIcons.clock_24_regular,
                  color: state.phase == LocalServerPhase.error
                      ? cs.error
                      : state.isRunning
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
                title: Text(context.l10n.localServerStatus),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      localServerStatusText(context, state),
                      style: state.phase == LocalServerPhase.error
                          ? TextStyle(color: cs.error)
                          : null,
                    ),
                    if (state.isDownloading) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: state.downloadProgress),
                    ],
                  ],
                ),
                trailing: state.phase == LocalServerPhase.error ||
                        state.phase == LocalServerPhase.disabled
                    ? TextButton(
                        onPressed: controller.start,
                        child: Text(
                          state.phase == LocalServerPhase.error
                              ? context.l10n.retry
                              : context.l10n.localServerSetupButton,
                        ),
                      )
                    : state.isRunning
                    ? IconButton(
                        tooltip: context.l10n.localServerRestart,
                        icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
                        onPressed: controller.restart,
                      )
                    : null,
              ),
              if (state.stagedUpdateVersion != null)
                ListTile(
                  leading: Icon(
                    FluentIcons.arrow_download_24_regular,
                    color: cs.primary,
                  ),
                  title: Text(
                    context.l10n.localServerUpdateReady(
                      state.stagedUpdateVersion!,
                    ),
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: state.isBusy ? null : controller.restart,
                    child: Text(context.l10n.localServerRestartToUpdate),
                  ),
                ),
              ListTile(
                leading: const Icon(FluentIcons.folder_24_regular),
                title: Text(context.l10n.localServerDataFolder),
                subtitle: Text(folderLabel),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: context.l10n.localServerOpenFolder,
                      icon: const Icon(FluentIcons.folder_open_24_regular),
                      onPressed: () async {
                        final dir = await controller.resolvedDataDir();
                        await openDirectoryInFileManager(dir);
                      },
                    ),
                    if (customDir != null)
                      IconButton(
                        tooltip: context.l10n.localServerResetFolder,
                        icon: const Icon(FluentIcons.arrow_reset_24_regular),
                        onPressed: state.isBusy
                            ? null
                            : () async {
                                final ok = await confirmAction(
                                  context,
                                  title: context.l10n.localServerSwitchFolderTitle,
                                  message: context.l10n.localServerSwitchFolderBody(
                                    context.l10n.localServerDataFolderDefault,
                                  ),
                                  action: context.l10n.localServerRestart,
                                );
                                if (ok) {
                                  stayOnConnectionAfterIdentityChange();
                                  await controller.setCustomDataDir(null);
                                }
                              },
                      ),
                  ],
                ),
                onTap: state.isBusy
                    ? null
                    : () => pickAndApplyLocalServerDataFolder(
                        context,
                        controller,
                        onConfirmed: stayOnConnectionAfterIdentityChange,
                      ),
              ),
              SettingsHighlightTarget(
                id: 'localServerPort',
                child: ListTile(
                  leading: const Icon(FluentIcons.plug_connected_24_regular),
                  title: Text(context.l10n.localServerPort),
                  subtitle: Text(
                    controller.customPort != null
                        ? '${controller.customPort}'
                        : context.l10n.localServerPortDefault(
                            state.activePort ?? kLocalServerDefaultPort,
                          ),
                  ),
                  enabled: !state.isBusy,
                  onTap: state.isBusy
                      ? null
                      : () => showLocalServerPortDialog(
                          context,
                          controller,
                          onConfirmed: stayOnConnectionAfterIdentityChange,
                        ),
                ),
              ),
              SettingsHighlightTarget(
                id: 'localServerLanAccess',
                child: CompactSwitchListTile(
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: const Icon(FluentIcons.wifi_1_24_regular),
                  title: Text(context.l10n.localServerLanAccess),
                  subtitle: Text(
                    authType == AuthType.none
                        ? context.l10n.localServerLanAccessSubtitle
                        : context.l10n.localServerLanAccessSignInSubtitle,
                  ),
                  value: controller.allowLan,
                  onChanged: state.isBusy
                      ? null
                      : (value) async {
                          stayOnConnectionAfterIdentityChange();
                          await controller.setAllowLan(value);
                        },
                ),
              ),
              if (controller.allowLan && state.isRunning) ...[
                if (state.lanUrls.isEmpty)
                  ListTile(
                    leading: const Icon(FluentIcons.globe_24_regular),
                    title: Text(context.l10n.localServerLanAddress),
                    subtitle: Text(context.l10n.localServerLanUnavailable),
                  )
                else
                  for (final url in state.lanUrls)
                    ListTile(
                      leading: const Icon(FluentIcons.globe_24_regular),
                      title: Text(context.l10n.localServerLanAddress),
                      subtitle: SelectableText(url),
                      trailing: IconButton(
                        tooltip: context.l10n.copyToClipboard,
                        icon: const Icon(FluentIcons.copy_24_regular),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (context.mounted) {
                            toast?.show(context.l10n.copied);
                          }
                        },
                      ),
                    ),
              ],
              SettingsHighlightTarget(
                id: 'localServerChannel',
                child: ListTile(
                  leading: const Icon(FluentIcons.branch_24_regular),
                  title: Text(context.l10n.localServerChannel),
                  subtitle: Text(
                    localServerChannelLabel(context, controller.channel),
                  ),
                  enabled: !state.isBusy,
                  onTap: state.isBusy
                      ? null
                      : () => showLocalServerChannelDialog(
                          context,
                          controller,
                          toast: toast,
                          onConfirmed: stayOnConnectionAfterIdentityChange,
                        ),
                ),
              ),
              ListTile(
                leading: const Icon(FluentIcons.arrow_sync_24_regular),
                title: Text(context.l10n.localServerCheckUpdate),
                enabled: !checkingUpdate.value && !state.isBusy,
                onTap: () async {
                  checkingUpdate.value = true;
                  try {
                    final result = await controller.checkForServerUpdate(
                      force: true,
                    );
                    if (!context.mounted) return;
                    switch (result.status) {
                      case LocalServerUpdateStatus.staged:
                        toast?.show(
                          context.l10n.localServerUpdateReady(result.version!),
                        );
                      case LocalServerUpdateStatus.upToDate:
                        toast?.show(context.l10n.localServerUpToDate);
                      case LocalServerUpdateStatus.failed:
                        toast?.showError(
                          context.l10n.localServerUpdateCheckFailed,
                        );
                    }
                  } finally {
                    if (context.mounted) checkingUpdate.value = false;
                  }
                },
              ),
              ListTile(
                leading: const Icon(FluentIcons.receipt_24_regular),
                title: Text(context.l10n.localServerViewLog),
                onTap: () => showLocalServerLogDialog(context, controller, toast),
              ),
              ListTile(
                leading: Icon(
                  FluentIcons.delete_24_regular,
                  color: cs.error,
                ),
                title: Text(
                  context.l10n.localServerRemoveFiles,
                  style: TextStyle(color: cs.error),
                ),
                onTap: state.isBusy
                    ? null
                    : () => showRemoveLocalServerDialog(
                        context,
                        controller,
                        onConfirmed: stayOnConnectionAfterIdentityChange,
                      ),
              ),
            ],
          ],
        ),
        if (enabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              context.l10n.localServerRemotePreserved,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
