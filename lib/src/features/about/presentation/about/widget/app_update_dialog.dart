// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../../../../constants/app_distribution.dart';
import '../../../../../constants/brand_icons.dart';
import '../../../../../constants/urls.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/launch_url_in_web.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../data/app_update.dart';
import '../../../data/hosted_web_update.dart';
import '../../../data/web_update_browser.dart';

void appUpdateDialog({
  required String title,
  required String newRelease,
  required BuildContext context,
  required Toast? toast,
  AppUpdateInfo? appUpdate,
  String? url,
  bool isServerUpdate = false,
  void Function(bool skip)? onSkipChanged,
}) {
  if (!isServerUpdate && isGooglePlayBuild) return;
  if (kIsWeb &&
      !isServerUpdate &&
      ProviderScope.containerOf(context).read(hostedWebProvider)) {
    return;
  }
  showDialog(
    context: context,
    builder: (context) => _AppUpdateDialog(
      title: title,
      newRelease: newRelease,
      toast: toast,
      appUpdate: appUpdate,
      url: url,
      isServerUpdate: isServerUpdate,
      onSkipChanged: onSkipChanged,
    ),
    animationStyle: context.motionStyle,
  );
}

bool _desktopInstallRunning = false;

enum _SelfUpdateStage { download, downloading, install, installing, failed }

class _AppUpdateDialog extends ConsumerStatefulWidget {
  const _AppUpdateDialog({
    required this.title,
    required this.newRelease,
    required this.toast,
    this.appUpdate,
    this.url,
    this.isServerUpdate = false,
    this.onSkipChanged,
  });

  final String title;
  final String newRelease;
  final Toast? toast;
  final AppUpdateInfo? appUpdate;
  final String? url;
  final bool isServerUpdate;
  final void Function(bool skip)? onSkipChanged;

  @override
  ConsumerState<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends ConsumerState<_AppUpdateDialog> {
  var _stage = _SelfUpdateStage.download;
  var _skip = false;
  double? _progress;
  // Dynamic keeps the updater out of the Play AOT binary.
  dynamic _task;
  File? _file;
  var _installing = false;

  @override
  void initState() {
    super.initState();
    if (!isGooglePlayBuild) _reuseVerifiedDownload();
  }

  @override
  void dispose() {
    _task?.cancel();
    _task = null;
    super.dispose();
  }

  // A verified APK survives the restart from granting "Install unknown apps".
  Future<void> _reuseVerifiedDownload() async {
    if (isGooglePlayBuild) return;
    final asset = widget.appUpdate?.asset;
    if (widget.isServerUpdate || asset?.digest == null) return;
    bool gate = false;
    try {
      gate = await ref.read(inAppSelfUpdateProvider.future);
    } catch (_) {
      return;
    }
    if (!gate || !mounted) return;
    final file = await verifiedPendingUpdate(
      version: widget.appUpdate!.version.toString(),
      asset: asset!,
    );
    if (!mounted || file == null) return;
    if (_stage != _SelfUpdateStage.download || _task != null) return;
    setState(() {
      _file = file;
      _stage = _SelfUpdateStage.install;
    });
  }

  bool get _staged {
    if (isGooglePlayBuild) return false;
    return !widget.isServerUpdate &&
        widget.appUpdate?.asset?.digest != null &&
        ref.watch(inAppSelfUpdateProvider).value == true;
  }

  Future<void> _startDownload() async {
    if (isGooglePlayBuild) return;
    final info = widget.appUpdate!;
    final asset = info.asset!;
    final task = _task = AppUpdateDownloadTask();
    setState(() {
      _stage = _SelfUpdateStage.downloading;
      _progress = null;
    });
    try {
      final file = await task.download(
        url: Uri.parse(asset.downloadUrl),
        version: info.version.toString(),
        expectedSize: asset.size,
        expectedDigest: asset.digest!,
        dir: await appUpdateDir(),
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          final percent = (received / total * 100).floor();
          final shown = _progress == null
              ? -1
              : (_progress! * 100).floor();
          if (percent != shown) {
            setState(() => _progress = received / total);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _file = file;
        _stage = _SelfUpdateStage.install;
      });
    } on AppUpdateCancelled {
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() => _stage = _SelfUpdateStage.failed);
    } finally {
      if (_task == task) _task = null;
    }
  }

  Future<void> _install() async {
    if (isGooglePlayBuild || _installing) return;
    final file = _file;
    if (file == null) return;
    final isWindows = !kIsWeb && Platform.isWindows;
    final isLinux = !kIsWeb && Platform.isLinux;
    final isDesktopSwap = isWindows || isLinux;
    if (isDesktopSwap && _desktopInstallRunning) return;
    _installing = true;
    if (isDesktopSwap) _desktopInstallRunning = true;
    var launched = false;
    try {
      if (isWindows) {
        setState(() => _stage = _SelfUpdateStage.installing);
        final install = windowsInstallDir();
        final staging = await stageWindowsUpdate(
          file,
          install,
          widget.appUpdate!.asset!.digest!,
        );
        if (staging == null) throw StateError('Staging failed');
        await Process.start(
          p.join(staging.path, 'tsumiru.exe'),
          const ['--finish-update'],
          mode: ProcessStartMode.detached,
        );
        await windowManager.close();
        launched = true;
        return;
      }
      if (isLinux) {
        setState(() => _stage = _SelfUpdateStage.installing);
        final target = await linuxAppImageFile();
        if (target == null) throw StateError('AppImage path unavailable');
        final replaced = await installLinuxAppImageUpdate(
          file,
          target,
          widget.appUpdate!.asset!.digest!,
        );
        if (!replaced) throw StateError('AppImage install failed');
        await deletePendingAppUpdate();
        await launchLinuxAppImageAfterExit(target);
        await windowManager.close();
        launched = true;
        return;
      }
      await requestAppInstall(file.path);
    } catch (_) {
      await deletePendingAppUpdate();
      if (mounted) setState(() => _stage = _SelfUpdateStage.failed);
    } finally {
      if (!launched) {
        _installing = false;
        if (isDesktopSwap) _desktopInstallRunning = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final staged = _staged;
    final busy = staged &&
        (_stage == _SelfUpdateStage.downloading ||
            _stage == _SelfUpdateStage.installing);
    final dialog = AlertDialog(
      title: Text(context.l10n.newUpdateAvailable),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.versionAvailable(widget.title, widget.newRelease)),
          if (busy)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(
                value: _stage == _SelfUpdateStage.installing ? null : _progress,
              ),
            ),
          if (staged && _stage == _SelfUpdateStage.failed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(context.l10n.inAppUpdateFailed),
            ),
          if (widget.onSkipChanged != null)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _skip,
              onChanged: (v) {
                setState(() => _skip = v ?? false);
                widget.onSkipChanged!(_skip);
              },
              title: Text(context.l10n.skipThisVersion),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _stage == _SelfUpdateStage.installing
              ? null
              : () => Navigator.pop(context),
          child: Text(context.l10n.close),
        ),
        if ((widget.url != null || !isGooglePlayBuild) && !busy)
          staged
              ? IconButton(
                  icon: const Icon(BrandIcons.github),
                  tooltip: context.l10n.gitHub,
                  onPressed: () {
                    launchUrlInWeb(
                      context,
                      widget.url ?? AppUrls.latestReleaseUrl.url,
                      widget.toast,
                    );
                    Navigator.pop(context);
                  },
                )
              : ElevatedButton.icon(
                  onPressed: () {
                    launchUrlInWeb(
                      context,
                      widget.url ?? AppUrls.latestReleaseUrl.url,
                      widget.toast,
                    );
                    Navigator.pop(context);
                  },
                  icon: const Icon(BrandIcons.github),
                  label: Text(context.l10n.gitHub),
                ),
        if (!isGooglePlayBuild && staged) _stagedAction(context),
      ],
    );
    return PopScope(
      canPop: _stage != _SelfUpdateStage.installing,
      child: dialog,
    );
  }

  Widget _stagedAction(BuildContext context) {
    final style = ElevatedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 16),
    );
    switch (_stage) {
      case _SelfUpdateStage.download:
        return ElevatedButton(
          style: style,
          onPressed: _startDownload,
          child: Text(context.l10n.download),
        );
      case _SelfUpdateStage.downloading:
        final progress = _progress;
        return ElevatedButton(
          style: style,
          onPressed: null,
          child: Text(
            progress == null
                ? context.l10n.downloading
                : context.l10n.downloadingWithProgress(
                    (progress * 100).floor(),
                  ),
          ),
        );
      case _SelfUpdateStage.install:
      case _SelfUpdateStage.installing:
        return ElevatedButton(
          style: style,
          onPressed: _stage == _SelfUpdateStage.installing ? null : _install,
          child: Text(context.l10n.install),
        );
      case _SelfUpdateStage.failed:
        return ElevatedButton(
          style: style,
          onPressed: _startDownload,
          child: Text(context.l10n.retry),
        );
    }
  }
}

MaterialBanner webBuildReloadBanner(BuildContext context) => MaterialBanner(
  content: Text(context.l10n.serverInstalledNewTsumiru),
  actions: [
    TextButton(
      onPressed: reloadWebBuild,
      child: Text(context.l10n.reloadWebBuild),
    ),
  ],
);
