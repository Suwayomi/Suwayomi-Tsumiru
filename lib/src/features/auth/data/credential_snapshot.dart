// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../constants/db_keys.dart';
import '../../../constants/enum.dart';
import '../../account/data/account_notice.dart';
import '../../account/data/signed_out.dart';
import '../../local_server/domain/local_server_state.dart';
import '../../offline/data/offline_server_identity.dart';
import 'secure_credentials_provider.dart';

/// Legacy unused password key, retained only for upgrade cleanup.
const kLegacyPasswordSecureKey = 'auth.password';
const kSimpleLoginCookieSecureKey = 'auth.simple.cookie';
const kSimpleLoginPasswordSecureKey = 'auth.simple.password';
const kUiAccessTokenSecureKey = 'auth.ui.accessToken';
const kUiRefreshTokenSecureKey = 'auth.ui.refreshToken';
const kUiAccountBindingSecureKey = 'auth.ui.accountBinding';
const kBasicCredentialsKey = 'auth.basic.credentials';
const kCustomHeadersKey = 'custom.headers';

/// Persist the full account set; the invalidation marker flags incomplete writes.
const kCredentialKeys = <String>[
  kLegacyPasswordSecureKey,
  kSimpleLoginCookieSecureKey,
  kSimpleLoginPasswordSecureKey,
  kUiAccessTokenSecureKey,
  kUiRefreshTokenSecureKey,
  kUiAccountBindingSecureKey,
  kBasicCredentialsKey,
];

const _kLocalCredentialKeys = <String>[
  kSimpleLoginCookieSecureKey,
  kSimpleLoginPasswordSecureKey,
  kUiAccessTokenSecureKey,
  kUiRefreshTokenSecureKey,
  kUiAccountBindingSecureKey,
  kBasicCredentialsKey,
];

/// Endpoint keys survive account invalidation and are persisted only when changed.
const kEndpointKeys = <String>[kCustomHeadersKey];

/// True when failed persistence means disk credentials may differ from memory.
bool credentialsInvalidated(
  SharedPreferences prefs, {
  bool localServer = false,
}) =>
    prefs.getBool(
      (localServer
              ? DBKeys.localServerAuthCredentialsInvalidated
              : DBKeys.authCredentialsInvalidated)
          .name,
    ) ??
    false;

Future<void> _markCredentialsInvalidated(
  SharedPreferences prefs, {
  required bool localServer,
}) => prefs.setBool(
  (localServer
          ? DBKeys.localServerAuthCredentialsInvalidated
          : DBKeys.authCredentialsInvalidated)
      .name,
  true,
);

Future<void> _clearCredentialInvalidation(
  SharedPreferences prefs, {
  required bool localServer,
}) => prefs.setBool(
  (localServer
          ? DBKeys.localServerAuthCredentialsInvalidated
          : DBKeys.authCredentialsInvalidated)
      .name,
  false,
);

class _SnapshotSlot {
  _SnapshotSlot(this.prefs, this.remote, this.local);

  final SharedPreferences prefs;
  final CredentialSnapshot remote;
  final CredentialSnapshot local;
}

final Expando<_SnapshotSlot> _snapshots = Expando('credential snapshot');

/// Shared across session containers by store identity; a new preferences instance starts a new run.
CredentialSnapshot credentialSnapshot(
  FlutterSecureStorage storage,
  SharedPreferences prefs, {
  bool localServer = false,
}) {
  final slot = _snapshots[storage];
  if (slot != null && identical(slot.prefs, prefs)) {
    return localServer ? slot.local : slot.remote;
  }
  final created = _SnapshotSlot(
    prefs,
    CredentialSnapshot._(storage, localServer: false),
    CredentialSnapshot._(storage, localServer: true),
  );
  _snapshots[storage] = created;
  return localServer ? created.local : created.remote;
}

Future<void> clearLocalServerAuthState(
  SharedPreferences prefs,
  FlutterSecureStorage storage,
) async {
  await prefs.remove(DBKeys.localServerAuthType.name);
  await prefs.remove(DBKeys.localServerAuthUsername.name);
  await prefs.remove(kLocalSignedOutPrefKey);
  await prefs.remove(kLocalAccountNoticePrefKey);
  final vault = credentialSnapshot(storage, prefs, localServer: true);
  await vault.ensureLoaded(prefs);
  await vault.update({
    for (final key in _kLocalCredentialKeys) key: null,
  }, prefs);
}

/// In-memory credential authority, loaded once per run and persisted as a complete set.
class CredentialSnapshot {
  CredentialSnapshot._(this._storage, {required this.localServer});

  final FlutterSecureStorage _storage;
  final bool localServer;
  final Map<String, String?> _values = {};
  Future<void>? _loading;
  ({String address, String username, String key})? _unreadAccount;
  bool _signInPrepared = false;
  Future<void> _persistTail = Future<void>.value();

  List<String> get _credentialKeys =>
      localServer ? _kLocalCredentialKeys : kCredentialKeys;

  List<String> get _endpointKeys => localServer ? const [] : kEndpointKeys;

  String _storageKey(String key) => localServer ? 'local.$key' : key;

  String? operator [](String key) => _values[key];

  /// Loads once; an invalidation marker starts signed out and clears only after cleanup succeeds.
  Future<void> ensureLoaded(SharedPreferences prefs) =>
      _loading ??= _load(prefs);

  Future<void> _load(SharedPreferences prefs) async {
    final invalidated = credentialsInvalidated(prefs, localServer: localServer);
    if (invalidated) {
      final deleted = await Future.wait(
        _credentialKeys.map((key) => deleteSecure(_storage, _storageKey(key))),
      );
      if (deleted.every((ok) => ok)) {
        await _clearCredentialInvalidation(prefs, localServer: localServer);
      }
    }
    for (final key in [..._credentialKeys, ..._endpointKeys]) {
      if (key == kLegacyPasswordSecureKey) continue;
      if (invalidated && _credentialKeys.contains(key)) continue;
      _values[key] = await readSecureOrAbsent(_storage, _storageKey(key));
    }
    if (!invalidated && keychainRefusedThisRun) {
      final authTypeKey = localServer
          ? DBKeys.localServerAuthType.name
          : DBKeys.authType.name;
      final key = switch (prefs.getInt(authTypeKey)) {
        final type when type == AuthType.basic.index => kBasicCredentialsKey,
        final type when type == AuthType.simpleLogin.index =>
          kSimpleLoginCookieSecureKey,
        final type when type == AuthType.uiLogin.index => kUiRefreshTokenSecureKey,
        _ => null,
      };
      if (key != null) {
        final port =
            prefs.getInt(DBKeys.localServerPort.name) ?? kLocalServerDefaultPort;
        _unreadAccount = (
          address: localServer
              ? 'http://127.0.0.1:$port'
              : serverAddress(
                  baseUrl: prefs.getString(DBKeys.serverUrl.name),
                  port:
                      prefs.getInt(DBKeys.serverPort.name) ??
                      DBKeys.serverPort.initial as int,
                  addPort: prefs.getBool(DBKeys.serverPortToggle.name) ?? true,
                ),
          username:
              prefs.getString(
                localServer
                    ? DBKeys.localServerAuthUsername.name
                    : DBKeys.authUsername.name,
              ) ??
              '',
          key: key,
        );
      }
    }
    if (!localServer && !invalidated && !keychainRefusedThisRun) {
      unawaited(deleteSecure(_storage, kLegacyPasswordSecureKey));
    }
  }

  void prepareSignIn(String? address, String? username, String credentialKey) {
    if (address != _unreadAccount?.address ||
        username == null ||
        username.isEmpty ||
        username.toLowerCase() != _unreadAccount?.username.toLowerCase() ||
        credentialKey != _unreadAccount?.key) {
      _unreadAccount = null;
    }
    _signInPrepared = true;
  }

  /// Updates memory, persists the complete account set, and marks partial failures as invalid.
  /// Endpoint changes are independent and never affect the marker.
  /// Returns whether the full account state reached storage.
  /// Set [invalidateOnFailure] false only when a durable legacy copy remains for migration.
  Future<bool> update(
    Map<String, String?> changes,
    SharedPreferences prefs, {
    bool invalidateOnFailure = true,
  }) {
    if ([
      kSimpleLoginCookieSecureKey,
      kUiRefreshTokenSecureKey,
      kBasicCredentialsKey,
    ].any(
      (key) =>
          changes.containsKey(key) &&
          (changes[key] != null || key == _unreadAccount?.key),
    )) {
      if (!_signInPrepared || !changes.containsKey(_unreadAccount?.key)) {
        _unreadAccount = null;
      }
      _signInPrepared = false;
    }
    _values.addAll(changes);
    final target = Map<String, String?>.from(_values);
    final result = _persistTail.then(
      (_) => _persist(
        target,
        changes,
        prefs,
        invalidateOnFailure: invalidateOnFailure,
      ),
    );
    _persistTail = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<bool> _persist(
    Map<String, String?> target,
    Map<String, String?> changes,
    SharedPreferences prefs, {
    required bool invalidateOnFailure,
  }) async {
    if (!changes.keys.any(_credentialKeys.contains)) {
      var complete = true;
      for (final key in _endpointKeys) {
        if (!changes.containsKey(key)) continue;
        final value = target[key];
        final saved = value == null
            ? await deleteSecure(_storage, _storageKey(key))
            : await writeSecure(_storage, _storageKey(key), value);
        if (!saved) complete = false;
      }
      return complete;
    }
    if (_unreadAccount != null) {
      if (!credentialsInvalidated(prefs, localServer: localServer) &&
          target[_unreadAccount?.key] != null) {
        markCredentialPersistenceFailed();
        return false;
      }
      _unreadAccount = null;
    }
    var complete = true;
    for (final key in _credentialKeys) {
      final value = target[key];
      if (value == null) continue;
      if (!await writeSecure(_storage, _storageKey(key), value)) {
        complete = false;
      }
    }
    for (final key in _credentialKeys) {
      if (target[key] != null) continue;
      if (!await deleteSecure(_storage, _storageKey(key))) complete = false;
    }
    for (final key in _endpointKeys) {
      if (!changes.containsKey(key)) continue;
      final value = target[key];
      if (value == null) {
        await deleteSecure(_storage, _storageKey(key));
      } else {
        await writeSecure(_storage, _storageKey(key), value);
      }
    }
    if (complete) {
      await _clearCredentialInvalidation(prefs, localServer: localServer);
    } else {
      if (invalidateOnFailure) {
        await _markCredentialsInvalidated(prefs, localServer: localServer);
      }
      markCredentialPersistenceFailed();
    }
    return complete;
  }
}
