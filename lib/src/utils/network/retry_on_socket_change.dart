// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../global_providers/global_providers.dart';

/// Runs [query] for the provider of [ref], and runs that provider again on a
/// socket change, but only if the query failed.
///
/// The socket client is replaced when the address changes or the network comes
/// back, which is when a query that failed offline can succeed. One that
/// succeeded is not repeated. A change during the query counts too: a query
/// still failing afterwards may have been sent to the previous address.
Future<T> retryOnSocketChange<T>(Ref ref, Future<T> Function() query) async {
  var failed = false;
  var changed = false;
  ref.listen(graphQlSubscriptionClientProvider, (_, _) {
    changed = true;
    if (failed) ref.invalidateSelf();
  });
  try {
    return await query();
  } catch (_) {
    failed = true;
    if (changed && ref.mounted) ref.invalidateSelf();
    rethrow;
  }
}
