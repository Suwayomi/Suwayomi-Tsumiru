// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../constants/endpoints.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/server_instance_lock.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';

/// Whether another Suwayomi than the recorded one answers at the active
/// address, in which case [ServerInstanceLock] sends it nothing.
final otherServerAtAddressProvider =
    NotifierProvider<OtherServerAtAddress, bool>(OtherServerAtAddress.new);

class OtherServerAtAddress extends Notifier<bool> {
  @override
  bool build() {
    final lock = ServerInstanceLock.instance;
    final address = Endpoints.baseApi(
      baseUrl: ref.watch(serverUrlProvider),
      port: ref.watch(serverPortProvider),
      addPort: ref.watch(serverPortToggleProvider).ifNull(),
      appendApiToUrl: false,
    );
    final changes = lock.changes.listen(
      (_) => state = lock.otherServerAt(address),
    );
    ref.onDispose(changes.cancel);
    return lock.otherServerAt(address);
  }
}
