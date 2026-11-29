// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import '../../../constants/enum.dart';
import '../../account/domain/account_binding.dart';
import '../../account/domain/server_account_origin.dart';

String? trackerOAuthOrigin({
  required AuthType mode,
  required String? configuredServer,
  required String? username,
  AccountBinding? binding,
}) => serverAccountOrigin(
  mode: mode,
  configuredServer: configuredServer,
  username: username,
  binding: binding,
);
