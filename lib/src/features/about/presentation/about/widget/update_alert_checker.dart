import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pub_semver/pub_semver.dart';

import '../../../../../constants/urls.dart';
import '../../../../../global_providers/global_providers.dart';
import '../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../routes/router_config.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/logger/logger.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../utils/network/first_screen_load.dart';
import '../../../../account/data/account_providers.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../offline/data/offline_server_identity_repository.dart';
import '../../../../settings/presentation/server/data/web_interface_repository.dart';
import '../../../data/about_repository.dart';
import '../../../data/hosted_web_update.dart';
import '../../../data/server_update_alerts_repository.dart';
import '../../../domain/server_update/server_update.dart';
import 'update_alert_dialog.dart';

bool isNewerServerVersion(String? candidate, String? current) {
  if (candidate == null || current == null) return false;
  try {
    final next = Version.parse(
      candidate.startsWith('v') ? candidate.substring(1) : candidate,
    );
    final running = Version.parse(
      current.startsWith('v') ? current.substring(1) : current,
    );
    return next.compareTo(running) > 0;
  } on FormatException {
    return false;
  }
}

class UpdateAlertChecker {
  UpdateAlertChecker(this.context, this.container);
  final BuildContext context;
  final ProviderContainer container;
  late final serverReminder = UpdateReminderStore(
    container.read(sharedPreferencesProvider),
    'server',
  );
  late final webReminder = UpdateReminderStore(
    container.read(sharedPreferencesProvider),
    'webUI',
  );
  Timer? _timer;
  bool _active = true, _busy = false;
  bool get _valid => _active && context.mounted;
  bool get _canManage => container
      .read(settledAccountAccessProvider)
      .allows(Enum$UserPermission.MANAGE_SETTINGS);
  Future<void> start() async {
    // Nothing here is urgent: the screen on display goes first.
    await container.read(firstScreenLoadProvider).wait();
    await _tick(check: false);
    if (!_valid || !_canManage) return;
    final remaining =
        updateCheckInterval.inMilliseconds -
        (DateTime.now().millisecondsSinceEpoch -
            serverReminder.lastUpdateCheck);
    _timer = Timer(
      Duration(
        milliseconds: remaining.clamp(0, updateCheckInterval.inMilliseconds),
      ),
      () {
        _timer = Timer.periodic(updateCheckInterval, (_) => _tick());
        _tick();
      },
    );
  }

  void dispose() {
    _active = false;
    _timer?.cancel();
  }

  Future<void> _open(bool Function() live, Widget dialog) => !live()
      ? Future.value()
      : showDialog<void>(
          context: context,
          barrierDismissible: false,
          animationStyle: context.motionStyle,
          builder: (_) => PopScope(canPop: false, child: dialog),
        );
  Future<void> _tick({bool check = true}) async {
    if (!_valid || _busy) return;
    final session = container
        .read(authCredentialsStoreProvider.notifier)
        .captureSession();
    final address = container.read(serverIdentityAddressProvider);
    bool live() => _valid && session();
    _busy = true;
    try {
      if (check && _canManage) {
        await serverReminder.checked();
      }
      final settings = await container
          .read(serverUpdateAlertsRepositoryProvider)
          .settings();
      final about = await container.read(aboutRepositoryProvider).getAbout();
      if (!context.mounted || !live() || settings == null) return;
      final l10n = context.l10n;
      Future<void> showUpdated({
        required String? previous,
        required String current,
        required bool inform,
        required UpdatedVersionDialog dialog,
        required void Function(String) store,
      }) async {
        if (current.isBlank) return;
        // Record the version before showing it: the shell recreates this
        // checker while account access settles, and a recreated checker, or a
        // restart with the dialog still open, must not show it again.
        store(current);
        if (previous.isNotBlank && previous != current && inform) {
          await _open(live, dialog);
        }
      }

      if (about != null) {
        final lastAddress = container.read(lastSeenServerAddressProvider);
        final sameServer = lastAddress.isBlank || lastAddress == address;
        await showUpdated(
          previous: sameServer
              ? container.read(lastSeenServerVersionProvider)
              : null,
          current: about.version,
          inform: settings.informVersionUpdated,
          dialog: UpdatedVersionDialog(
            info: l10n.serverVersionUpdated(about.version, about.buildType),
            changelog: about.buildType.toLowerCase() == 'stable'
                ? 'https://github.com/Suwayomi/Suwayomi-Server/releases/tag/${about.version}'
                : 'https://github.com/Suwayomi/Suwayomi-Server/blob/master/CHANGELOG.md',
          ),
          store: (version) {
            container
                .read(lastSeenServerVersionProvider.notifier)
                .update(version);
            container
                .read(lastSeenServerAddressProvider.notifier)
                .update(address);
          },
        );
      }
      if (!live()) return;
      final hosted = container.read(hostedWebProvider);
      final repository = container.read(webInterfaceRepositoryProvider);
      final installed = hosted ? await repository.installed() : null;
      if (!live()) return;
      final changelog = installed?.channel == Enum$WebUIChannel.STABLE
          ? AppUrls.latestReleaseUrl.url
          : AppUrls.whatsNew.url;
      if (installed != null) {
        await showUpdated(
          previous: container.read(lastSeenWebUIVersionProvider),
          current: installed.tag,
          inform: settings.webUIInformVersionUpdated,
          dialog: UpdatedVersionDialog(
            info: l10n.tsumiruVersionUpdated(
              installed.tag,
              installed.channel.name,
            ),
            changelog: changelog,
          ),
          store: container.read(lastSeenWebUIVersionProvider.notifier).update,
        );
      }
      if (!live() || !_canManage || !check) return;
      ServerUpdate? serverUpdate;
      if (settings.informAvailableUpdate) {
        final updates = await container
            .read(aboutRepositoryProvider)
            .checkServerUpdate();
        serverUpdate = updates
            ?.where((update) => update.channel == about?.buildType)
            .firstOrNull;
      }
      final webSettings = live() && _canManage && hosted
          ? await repository.settings()
          : null;
      if (!live() || !_canManage) return;
      final checkWeb =
          webSettings?.webUIFlavor == Enum$WebUIFlavor.TSUMIRU &&
          webSettings?.webUIUpdateCheckInterval == 0 &&
          settings.webUIInformAvailableUpdate;
      final webUpdate = checkWeb ? await repository.check() : null;
      if (!live() || !_canManage) return;
      final update = serverUpdate;
      if (context.mounted &&
          live() &&
          settings.informAvailableUpdate &&
          about != null &&
          (update?.tag).isNotBlank &&
          isNewerServerVersion(update!.tag, about.version) &&
          update.url != null &&
          serverReminder.show(update.tag!) &&
          GoRouter.of(context).routeInformationProvider.value.uri.path !=
              const AboutRoute().location) {
        // Snooze on display for the same reason; Ignore still overrides it.
        await serverReminder.remindLater();
        await _open(
          live,
          UpdateAlertDialog(
            info: l10n.serverVersionAvailable(
              update.tag!,
              update.channel ?? '',
            ),
            downloadUrl: update.url,
            onRemindLater: serverReminder.remindLater,
            onIgnore: () => serverReminder.ignore(update.tag!),
          ),
        );
      }
      if (live() &&
          _canManage &&
          checkWeb &&
          webUpdate?.updateAvailable == true &&
          webReminder.show(webUpdate!.tag)) {
        await webReminder.remindLater();
        await _open(
          live,
          UpdateAlertDialog(
            info: l10n.tsumiruVersionAvailable(
              webUpdate.tag,
              webUpdate.channel.name,
            ),
            changelogUrl: changelog,
            onRemindLater: webReminder.remindLater,
            onIgnore: () => webReminder.ignore(webUpdate.tag),
          ),
        );
      }
    } catch (error, stack) {
      if (!live()) return;
      logger.w('Update check failed', error: error, stackTrace: stack);
    } finally {
      _busy = false;
    }
  }
}
