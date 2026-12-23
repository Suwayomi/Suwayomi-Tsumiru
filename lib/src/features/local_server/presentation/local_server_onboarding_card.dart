// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../../../widgets/compact_switch.dart';
import '../../../widgets/custom_circular_progress_indicator.dart';
import '../data/local_server_controller.dart';
import '../data/local_server_paths.dart';
import '../domain/local_server_state.dart';
import 'local_server_dialogs.dart';

class LocalServerOnboardingCard extends ConsumerWidget {
  const LocalServerOnboardingCard({
    super.key,
    required this.onToggle,
    required this.onReady,
  });

  final ValueChanged<bool> onToggle;
  final VoidCallback onReady;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktopPlatform) return const SizedBox.shrink();
    final controller = ref.watch(localServerControllerProvider);
    final enabled = ref.watch(localServerEnabledProvider);
    final state = ref.watch(localServerStateProvider);
    final cs = Theme.of(context).colorScheme;
    final customDir = controller.customDataDir;
    final folderLabel = customDir == null
        ? context.l10n.localServerDataFolderDefault
        : friendlyDataDirLabel(
            customDir,
            savedDisplayName: controller.customDataDirDisplay,
          );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CompactSwitchListTile(
              controlAffinity: ListTileControlAffinity.trailing,
              secondary: const Icon(FluentIcons.desktop_24_regular),
              title: Text(context.l10n.localServerOnboardingTitle),
              subtitle: Text(context.l10n.localServerOnboardingSubtitle),
              value: enabled,
              onChanged: (value) async {
                await controller.setEnabled(value, startNow: false);
                if (!context.mounted) return;
                onToggle(value);
              },
            ),
            if (enabled) ...[
              const Divider(height: 1),
              ListTile(
                dense: true,
                leading: const Icon(FluentIcons.folder_24_regular, size: 20),
                title: Text(context.l10n.localServerDataFolder),
                subtitle: Text(folderLabel),
                trailing: TextButton(
                  onPressed: state.isBusy
                      ? null
                      : () => pickAndApplyLocalServerDataFolder(
                          context,
                          controller,
                          confirmRestart: false,
                          restartIfEnabled: controller.state.isRunning,
                        ),
                  child: Text(context.l10n.localServerChooseFolder),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (state.isBusy) ...[
                      Row(
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: BusyCircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              localServerStatusText(context, state),
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                      if (state.isDownloading) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: state.downloadProgress),
                      ],
                    ] else if (state.isRunning) ...[
                      Row(
                        children: [
                          Icon(
                            FluentIcons.checkmark_circle_24_regular,
                            color: cs.primary,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              localServerStatusText(context, state),
                              style: TextStyle(color: cs.primary),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      if (state.phase == LocalServerPhase.error) ...[
                        Text(
                          localServerErrorText(context, state),
                          style: TextStyle(color: cs.error),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () async {
                                final prefs =
                                    ref.read(sharedPreferencesProvider);
                                final ok = await controller.start(
                                  beforeSessionReady: () async {
                                    await prefs.setInt('onboarding.step', 2);
                                  },
                                );
                                if (ok && context.mounted) onReady();
                              },
                              icon: const Icon(
                                FluentIcons.arrow_download_24_regular,
                              ),
                              label: Text(
                                state.phase == LocalServerPhase.error
                                    ? context.l10n.retry
                                    : context.l10n.localServerSetupButton,
                              ),
                            ),
                          ),
                          if (state.phase == LocalServerPhase.error) ...[
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => showLocalServerLogDialog(
                                context,
                                controller,
                                ref.read(toastProvider),
                              ),
                              child: Text(context.l10n.localServerViewLog),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
