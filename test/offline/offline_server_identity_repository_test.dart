import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';

void main() {
  test('the identity address prefers the external one, else the default', () {
    expect(
      identityBaseUrl(
        active: 'http://192.168.1.10:4567',
        external: 'https://reader.test',
      ),
      'https://reader.test',
    );
    expect(
      identityBaseUrl(active: 'http://192.168.1.10:4567', external: ' '),
      'http://192.168.1.10:4567',
    );
    final cleared = identityBaseUrl(active: null, external: null);
    expect(cleared, isNull);
    expect(
      serverAddress(baseUrl: cleared, port: null, addPort: false),
      serverAddress(
        baseUrl: DBKeys.serverUrl.initial as String,
        port: null,
        addPort: false,
      ),
    );
  });

  test('uses a same-address cached identity only on connection loss', () {
    expect(
      cachedServerIdForFailure(
        error: const SocketException('offline'),
        currentAddress: 'https://reader.test:443',
        cachedAddress: 'https://reader.test:443',
        cachedId: 'cached-id',
      ),
      'cached-id',
    );
    expect(
      cachedServerIdForFailure(
        error: StateError('metadata write failed'),
        currentAddress: 'https://reader.test:443',
        cachedAddress: 'https://reader.test:443',
        cachedId: 'cached-id',
      ),
      isNull,
    );
  });
}
