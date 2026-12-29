// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../../../widgets/custom_circular_progress_indicator.dart';
import '../../../widgets/deferred_listenable_builder.dart';
import '../../../widgets/desktop/desktop_title_bar.dart';
import '../../../widgets/desktop/desktop_top_bar.dart';
import '../../../widgets/tsumiru_logo.dart';
import '../../onboarding/data/onboarding_complete.dart';
import '../data/local_server_controller.dart';
import '../domain/local_server_state.dart';
import 'local_server_dialogs.dart';

class LocalServerStartupGate extends ConsumerWidget {
  const LocalServerStartupGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktopPlatform) return const SizedBox.shrink();
    final onboarded = ref.watch(onboardingCompleteProvider) ?? false;
    if (!onboarded) return const SizedBox.shrink();
    final enabled = ref.watch(localServerEnabledProvider);
    if (!enabled) return const SizedBox.shrink();
    final state = ref.watch(localServerStateProvider);
    if (state.isRunning || state.phase == LocalServerPhase.disabled) {
      return const SizedBox.shrink();
    }
    final router = ref.watch(routerConfigProvider);
    return DeferredListenableBuilder(
      listenable: Listenable.merge([
        router.routeInformationProvider,
        router.routerDelegate,
      ]),
      builder: (context, child) {
        final path = router.routerDelegate.currentConfiguration.uri.path;
        if (path.contains('connection')) {
          return const SizedBox.shrink();
        }
        return child!;
      },
      child: HeroControllerScope.none(
        child: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => Consumer(
              builder: (context, ref, _) {
                final outerTitleBarHidden =
                    showsMergedTopBar(context) &&
                    ref.watch(mergedTopBarRegistryProvider) > 0;
                return Column(
                  children: [
                    if (outerTitleBarHidden) const DesktopTitleBar(),
                    const Expanded(child: _StartupGateBody()),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StartupGateBody extends ConsumerWidget {
  const _StartupGateBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localServerStateProvider);
    final controller = ref.read(localServerControllerProvider);
    final toast = ref.read(toastProvider);
    final cs = Theme.of(context).colorScheme;
    final isError = state.phase == LocalServerPhase.error;

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isError)
                  Icon(
                    FluentIcons.error_circle_48_regular,
                    size: 56,
                    color: cs.error,
                  )
                else
                  const TsumiruLogo(size: 72),
                const SizedBox(height: 20),
                Text(
                  localServerStatusText(context, state),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                if (!isError) ...[
                  if (state.isDownloading)
                    LinearProgressIndicator(value: state.downloadProgress)
                  else
                    const BusyCircularProgressIndicator(),
                  const SizedBox(height: 20),
                  TextButton(
                    onPressed: () => controller.setEnabled(false),
                    child: Text(context.l10n.localServerUseRemote),
                  ),
                ] else ...[
                  if (state.errorDetail != null &&
                      state.errorKind != LocalServerErrorKind.dataDirUnavailable)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        state.errorDetail!,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: controller.start,
                        child: Text(context.l10n.retry),
                      ),
                      if (state.errorKind ==
                          LocalServerErrorKind.portUnavailable)
                        FilledButton.tonal(
                          onPressed: () =>
                              showLocalServerPortDialog(context, controller),
                          child: Text(context.l10n.localServerPort),
                        ),
                      if (state.errorKind ==
                              LocalServerErrorKind.portUnavailable &&
                          controller.customPort != null)
                        OutlinedButton(
                          onPressed: () => controller.setCustomPort(null),
                          child: Text(context.l10n.localServerPortReset),
                        ),
                      if (state.errorKind ==
                          LocalServerErrorKind.dataDirUnavailable)
                        FilledButton.tonal(
                          onPressed: () => pickAndApplyLocalServerDataFolder(
                            context,
                            controller,
                            confirmRestart: false,
                          ),
                          child: Text(context.l10n.localServerChooseFolder),
                        ),
                      if (state.errorKind ==
                              LocalServerErrorKind.dataDirUnavailable &&
                          controller.customDataDir != null)
                        OutlinedButton(
                          onPressed: () => controller.setCustomDataDir(null),
                          child: Text(context.l10n.localServerResetFolder),
                        ),
                      OutlinedButton(
                        onPressed: () =>
                            showLocalServerLogDialog(context, controller, toast),
                        child: Text(context.l10n.localServerViewLog),
                      ),
                      TextButton(
                        onPressed: () => controller.setEnabled(false),
                        child: Text(context.l10n.localServerUseRemote),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
