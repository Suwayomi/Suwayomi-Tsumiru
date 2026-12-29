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
import '../../auth/data/custom_headers_store.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';

/// Whether another Suwayomi than the recorded one answers at the active
/// address, in which case [ServerInstanceLock] sends it nothing.
final otherServerAtAddressProvider =
    NotifierProvider<OtherServerAtAddress, bool>(OtherServerAtAddress.new);

class OtherServerAtAddress extends Notifier<bool> {
  late String _address;

  @override
  bool build() {
    final lock = ServerInstanceLock.instance;
    final address = _address = Endpoints.baseApi(
      baseUrl: ref.watch(serverUrlProvider),
      port: ref.watch(serverPortProvider),
      addPort: ref.watch(serverPortToggleProvider).ifNull(),
      appendApiToUrl: false,
    );
    final changes = lock.changes.listen(
      (_) => state = lock.otherServerAt(address),
    );
    ref.onDispose(changes.cancel);
    // Nothing else may ask the address again while the app is offline.
    final networkChanges = lock.networkChanges.listen((_) {
      if (lock.otherServerAt(address)) unawaited(checkAgain());
    });
    ref.onDispose(networkChanges.cancel);
    return lock.otherServerAt(address);
  }

  /// Asks the address again, for a screen with no request of its own to retry.
  Future<void> checkAgain() async {
    final lock = ServerInstanceLock.instance..recheckRefused();
    final address = _address;
    final headers = await ref.read(customHttpHeadersProvider.future);
    lock.record(address, await probeServer(address, customHeaders: headers));
  }
}
