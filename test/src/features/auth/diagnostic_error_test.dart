// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/auth/data/auth_coordinator.dart';

class _Error implements Exception {
  const _Error(this.message);
  final String message;
  @override
  String toString() => message;
}

void main() {
  test('a failed lookup never logs the hostname', () {
    final line = describeDiagnosticError(
      const _Error(
        "ClientException with SocketException: Failed host lookup: "
        "'reader.example.net' (OS Error: No address associated with hostname)",
      ),
    );
    expect(line, contains("Failed host lookup: '<host>'"));
    expect(line, isNot(contains('reader.example.net')));
  });

  test('a timeout masks the host and the URI it names', () {
    final line = describeDiagnosticError(
      const _Error(
        'ClientException with SocketException: HTTP connection timed out, '
        'host: reader.example.net, port: 443, '
        'uri=https://reader.example.net/api/graphql',
      ),
    );
    expect(line, isNot(contains('reader.example.net')));
    expect(line, contains('host: <host>'));
  });

  test('an error without an address is unchanged', () {
    expect(
      describeDiagnosticError(StateError('Credentials are changing')),
      'StateError: Bad state: Credentials are changing',
    );
  });
}
