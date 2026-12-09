// Copyright (c) 2023 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../../../../../../constants/db_keys.dart';
import '../../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../../utils/misc/toast/toast.dart';
import '../../../../../../../widgets/async_buttons/async_text_button.dart';
import '../../../../../../auth/data/custom_headers_store.dart';
import '../../../../../../onboarding/data/server_discovery.dart';
import '../server_port_tile/server_port_tile.dart';
import 'server_url_tile.dart';

class ServerSearchButton extends ConsumerWidget {
  const ServerSearchButton({super.key, this.text});
  final String? text;
  Future<void> _update(String url, WidgetRef ref) async {
    final tempUrl = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    // Preserve the old single-URL setup when discovery is the first address a
    // user enters. They can add a remote address later without losing this LAN
    // connection as the fallback.
    // Read before the await, like the headers in [getServerAddress].
    final lan = ref.read(serverLanUrlProvider.notifier);
    if (ref.read(serverExternalUrlProvider) == DBKeys.serverUrl.initial) {
      await ref.read(serverExternalUrlProvider.notifier).update(tempUrl);
    }
    lan.update(tempUrl);
  }

  /// Searches the configured port for the first server, this device's own
  /// first, which keeps the loopback default.
  Future<String?> getServerAddress(WidgetRef ref, int port) async {
    // Read before the first await: the button can be gone by the time it ends.
    final headers = ref.read(customHttpHeadersProvider).value;
    final ip = await localLanIp();
    if (ip == null || ip.isEmpty) return null;
    final found = await findFirstServerOnLan(
      ip: ip,
      port: port,
      confirm: (url) =>
          confirmLanServer(url, client: http.Client(), extraHeaders: headers),
    );
    if (found == null) return null;
    if (found.host == ip) return DBKeys.serverUrl.initial;
    return 'http://${found.host}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final port = ref.watch(serverPortProvider);
    final addPort = ref.watch(serverPortToggleProvider).ifNull();
    if (!addPort) return const SizedBox.shrink();
    return AsyncTextButton(
      icon: const Icon(FluentIcons.search_24_regular),
      onPressed: port != null
          ? () async {
              final value = await getServerAddress(ref, port);
              if (!context.mounted) return;
              if (value != null) {
                await _update(value, ref);
              } else {
                ref.read(toastProvider)?.showError(context.l10n.noServerFound);
              }
            }
          : null,
      child: Text(context.l10n.findServer),
    );
  }
}
