// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../../widgets/popup_widgets/confirm_action.dart';
import '../../offline/presentation/offline_settings_format.dart';
import '../data/local_server_controller.dart';
import '../data/local_server_paths.dart';
import '../domain/local_server_state.dart';

String localServerStatusText(BuildContext context, LocalServerState state) {
  final l10n = context.l10n;
  return switch (state.phase) {
    LocalServerPhase.disabled => l10n.localServerStatusOff,
    LocalServerPhase.downloadingRuntime =>
      state.downloadTotal > 0
          ? '${l10n.localServerStatusDownloadingRuntime} '
                '${formatBytes(state.downloadReceived)} / '
                '${formatBytes(state.downloadTotal)}'
          : l10n.localServerStatusDownloadingRuntime,
    LocalServerPhase.downloadingServer =>
      state.downloadTotal > 0
          ? '${l10n.localServerStatusDownloadingServer} '
                '${formatBytes(state.downloadReceived)} / '
                '${formatBytes(state.downloadTotal)}'
          : l10n.localServerStatusDownloadingServer,
    LocalServerPhase.extracting => l10n.localServerStatusExtracting,
    LocalServerPhase.starting => l10n.localServerStatusStarting,
    LocalServerPhase.stopping => l10n.localServerStatusStopping,
    LocalServerPhase.running => () {
      final parts = [
        if (state.serverVersion != null && state.serverVersion!.isNotEmpty)
          state.serverVersion!,
        if (state.activePort != null) '127.0.0.1:${state.activePort}',
      ];
      return parts.isEmpty
          ? l10n.localServerStatusRunning
          : l10n.localServerStatusRunningDetail(parts.join(' · '));
    }(),
    LocalServerPhase.error => localServerErrorText(context, state),
  };
}

String localServerErrorText(BuildContext context, LocalServerState state) {
  final l10n = context.l10n;
  return switch (state.errorKind) {
    LocalServerErrorKind.dataDirUnavailable => l10n.localServerErrorDataDir,
    LocalServerErrorKind.portUnavailable => l10n.localServerErrorPortUnavailable,
    LocalServerErrorKind.downloadFailed => l10n.localServerErrorDownload,
    LocalServerErrorKind.verificationFailed => l10n.localServerErrorVerify,
    LocalServerErrorKind.crashed => l10n.localServerErrorCrashed,
    LocalServerErrorKind.startFailed => l10n.localServerErrorStart,
    LocalServerErrorKind.none => l10n.localServerStatusError,
  };
}

String localServerChannelLabel(
  BuildContext context,
  LocalServerChannel channel,
) => switch (channel) {
  LocalServerChannel.stable => context.l10n.localServerChannelStable,
  LocalServerChannel.preview => context.l10n.localServerChannelPreview,
};

String? filePathFromDirectoryUri(Uri? uri) =>
    uri == null ? null : (uri.scheme == 'file' ? uri.toFilePath() : uri.path);

Future<bool> pickAndApplyLocalServerDataFolder(
  BuildContext context,
  LocalServerController controller, {
  bool confirmRestart = true,
  bool restartIfEnabled = true,
  VoidCallback? onConfirmed,
}) async {
  final current = await controller.resolvedDataDir();
  final initial = await directoryExists(current) ? current : null;
  Uri? pickedUri;
  try {
    pickedUri = await FilePicker.pickDirectory(
      dialogTitle: context.mounted ? context.l10n.localServerDataFolder : null,
      initialDirectory: initial,
    );
  } catch (_) {
    return false;
  }
  final picked = filePathFromDirectoryUri(pickedUri);
  if (picked == null || picked.trim().isEmpty || !context.mounted) return false;
  final path = picked.trim();
  final label = friendlyDataDirLabel(path);

  final isNetwork = await isLikelyNetworkPath(path);
  if (!context.mounted) return false;
  if (isNetwork) {
    final proceed = await confirmAction(
      context,
      title: context.l10n.localServerNasWarningTitle,
      message: context.l10n.localServerNasWarningBody,
      action: context.l10n.localServerUseAnyway,
    );
    if (!proceed || !context.mounted) return false;
  } else if (isFlatpakPortalPath(path)) {
    final proceed = await confirmAction(
      context,
      title: context.l10n.localServerPortalWarningTitle,
      message: context.l10n.localServerPortalWarningBody,
      action: context.l10n.localServerUseAnyway,
    );
    if (!proceed || !context.mounted) return false;
  }

  if (confirmRestart && controller.enabled && restartIfEnabled) {
    final proceed = await confirmAction(
      context,
      title: context.l10n.localServerSwitchFolderTitle,
      message: context.l10n.localServerSwitchFolderBody(label),
      action: context.l10n.localServerRestart,
    );
    if (!proceed || !context.mounted) return false;
  }

  onConfirmed?.call();
  await controller.setCustomDataDir(
    path,
    displayName: label,
    restartIfEnabled: restartIfEnabled,
  );
  return true;
}

Future<void> showLocalServerLogDialog(
  BuildContext context,
  LocalServerController controller,
  Toast? toast,
) async {
  final paths = await controller.paths();
  final logText = await readLocalServerLogTail(paths.logPath);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    animationStyle: context.motionStyle,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.l10n.localServerViewLog),
      content: SizedBox(
        width: 640,
        height: 380,
        child: logText.trim().isEmpty
            ? Center(child: Text(ctx.l10n.localServerLogEmpty))
            : SingleChildScrollView(
                reverse: true,
                child: SelectableText(
                  logText,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
      ),
      actions: [
        if (logText.trim().isNotEmpty)
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: logText));
              if (ctx.mounted) {
                toast?.show(ctx.l10n.copied);
              }
            },
            child: Text(ctx.l10n.copyToClipboard),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.close),
        ),
      ],
    ),
  );
}

Future<void> showRemoveLocalServerDialog(
  BuildContext context,
  LocalServerController controller, {
  VoidCallback? onConfirmed,
}) async {
  var includeData = false;
  final confirmed = await showDialog<bool>(
    context: context,
    animationStyle: context.motionStyle,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(ctx.l10n.localServerRemoveFilesTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              includeData
                  ? ctx.l10n.localServerRemoveAllBody
                  : ctx.l10n.localServerRemoveFilesBody,
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: includeData,
              onChanged: (v) => setState(() => includeData = v ?? false),
              title: Text(ctx.l10n.localServerAlsoDeleteData),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.cancel),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.localServerRemove),
          ),
        ],
      ),
    ),
  );
  if (confirmed == true) {
    onConfirmed?.call();
    await controller.removeFiles(includeDefaultData: includeData);
  }
}

Future<void> showLocalServerPortDialog(
  BuildContext context,
  LocalServerController controller, {
  VoidCallback? onConfirmed,
}) async {
  final textController = TextEditingController(
    text: (controller.customPort ?? kLocalServerDefaultPort).toString(),
  );
  String? errorText;
  var checking = false;

  try {
    await showDialog<void>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> submit() async {
            final parsed = int.tryParse(textController.text.trim());
            if (parsed == null ||
                parsed < kLocalServerMinPort ||
                parsed > kLocalServerMaxPort) {
              setState(() => errorText = ctx.l10n.localServerPortOutOfRange);
              return;
            }
            setState(() {
              checking = true;
              errorText = null;
            });
            final err = await controller.setCustomPort(
              parsed,
              onBeforeRestart: onConfirmed,
            );
            if (!ctx.mounted) return;
            if (err == null) {
              Navigator.pop(ctx);
              return;
            }
            setState(() {
              checking = false;
              errorText = err == LocalServerPortError.outOfRange
                  ? ctx.l10n.localServerPortOutOfRange
                  : ctx.l10n.localServerPortUnavailable(parsed);
            });
          }

          return AlertDialog(
            title: Text(ctx.l10n.localServerPort),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ctx.l10n.localServerPortHint),
                const SizedBox(height: 12),
                TextField(
                  controller: textController,
                  autofocus: true,
                  enabled: !checking,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: ctx.l10n.localServerPort,
                    errorText: errorText,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => submit(),
                ),
              ],
            ),
            actions: [
              if (controller.customPort != null)
                TextButton(
                  onPressed: checking
                      ? null
                      : () async {
                          setState(() => checking = true);
                          await controller.setCustomPort(
                            null,
                            onBeforeRestart: onConfirmed,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                  child: Text(ctx.l10n.localServerPortReset),
                ),
              TextButton(
                onPressed: checking ? null : () => Navigator.pop(ctx),
                child: Text(ctx.l10n.cancel),
              ),
              FilledButton(
                onPressed: checking ? null : submit,
                child: Text(ctx.l10n.save),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    textController.dispose();
  }
}

Future<void> showLocalServerChannelDialog(
  BuildContext context,
  LocalServerController controller, {
  Toast? toast,
  VoidCallback? onConfirmed,
}) async {
  final current = controller.channel;
  final picked = await showDialog<LocalServerChannel>(
    context: context,
    animationStyle: context.motionStyle,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.l10n.localServerChannel),
      content: RadioGroup<LocalServerChannel>(
        groupValue: current,
        onChanged: (value) {
          if (value != null) Navigator.pop(ctx, value);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RadioListTile<LocalServerChannel>(
              value: LocalServerChannel.stable,
              title: Text(ctx.l10n.localServerChannelStable),
            ),
            RadioListTile<LocalServerChannel>(
              value: LocalServerChannel.preview,
              title: Text(ctx.l10n.localServerChannelPreview),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.l10n.cancel),
        ),
      ],
    ),
  );
  if (picked == null || picked == current || !context.mounted) return;
  final downgrade =
      current == LocalServerChannel.preview &&
      picked == LocalServerChannel.stable;
  final ok = await confirmAction(
    context,
    title: context.l10n.localServerChannelSwitchTitle,
    message: downgrade
        ? context.l10n.localServerChannelDowngradeBody
        : context.l10n.localServerChannelSwitchBody(
            localServerChannelLabel(context, picked),
          ),
    action: context.l10n.localServerRestart,
  );
  if (!ok) return;
  final result = await controller.setChannel(
    picked,
    onBeforeRestart: onConfirmed,
  );
  if (result == LocalServerChannelSwitchResult.failed && context.mounted) {
    toast?.showError(context.l10n.localServerErrorDownload);
  }
}
