// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../constants/endpoints.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/endpoint_selection.dart';
import '../../../utils/network/server_instance_lock.dart';
import '../../../utils/platform/web_auth_mode.dart';
import '../../auth/data/custom_headers_store.dart';
import '../../local_server/data/local_server_controller.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'server_reachability.dart';

/// Whether another Suwayomi than the recorded one answers at the active
/// address, in which case [ServerInstanceLock] sends it nothing. Another one
/// at the LAN address counts only while the server is unreachable: otherwise
/// the external address is used instead. Always false on the web, where the
/// browser owns the connections and nothing is held.
final otherServerAtAddressProvider =
    NotifierProvider<OtherServerAtAddress, bool>(OtherServerAtAddress.new);

class OtherServerAtAddress extends Notifier<bool> {
  Set<String> _addresses = const {};

  @override
  bool build() {
    _addresses = const {};
    if (ref.watch(isWebProvider)) return false;
    final port = ref.watch(serverPortProvider);
    final addPort = ref.watch(serverPortToggleProvider).ifNull();
    String base(String? url) => Endpoints.baseApi(
      baseUrl: url,
      port: port,
      addPort: addPort,
      appendApiToUrl: false,
    );
    final active = base(ref.watch(serverUrlProvider));
    final lanUrl = ref.watch(localServerEnabledProvider)
        ? null
        : normaliseServerUrl(ref.watch(serverLanUrlProvider));
    final lan = lanUrl == null ? null : base(lanUrl);
    _addresses = {active, ?lan};
    final unreachable = ref.watch(serverUnreachableProvider);
    final lock = ServerInstanceLock.instance;
    bool seen() =>
        lock.otherServerAt(active) ||
        (unreachable && lan != null && lock.otherServerAt(lan));

    final changes = lock.changes.listen((_) => state = seen());
    ref.onDispose(changes.cancel);
    // Nothing else may ask the address again while the app is offline.
    final networkChanges = lock.networkChanges.listen(
      (_) => unawaited(checkAgain()),
    );
    ref.onDispose(networkChanges.cancel);
    return seen();
  }

  /// Asks the addresses again if another server was seen at one, for a screen
  /// with no request of its own to retry.
  Future<void> checkAgain() async {
    final lock = ServerInstanceLock.instance;
    final addresses = _addresses;
    if (!addresses.any(lock.otherServerAt)) return;
    lock.recheckRefused();
    final record = lock.recorder();
    Map<String, String>? headers;
    try {
      headers = await ref.read(customHttpHeadersProvider.future);
    } catch (_) {
      // Unreadable headers are not sent, as in the lock's own checks.
    }
    await Future.wait([
      for (final address in addresses)
        probeServer(
          address,
          customHeaders: headers,
        ).then((probe) => record(address, probe)),
    ]);
    // The user's server answers at the active address again, whatever holds
    // the LAN one.
    if (ref.mounted && lock.recordedServerAt(addresses.first)) {
      ref.read(serverUnreachableProvider.notifier).set(false);
    }
  }
}
