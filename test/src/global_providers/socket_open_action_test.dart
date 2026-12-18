// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

String _tokenExpiringAt(DateTime exp) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.'
      '${part({'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

void main() {
  final now = DateTime.utc(2026, 12, 17, 22, 36, 44);

  test('a token still live when connection_init arrives keeps the socket', () {
    expect(
      socketOpenAction(
        sentToken: _tokenExpiringAt(now.add(const Duration(seconds: 70))),
        currentToken: null,
        now: now,
      ),
      SocketOpenAction.keep,
    );
  });

  test(
    'an attempt held past its token expiry reconnects with the live token',
    () {
      // 17/12 22:33:13: built with 70 s left, opened after the app came back.
      expect(
        socketOpenAction(
          sentToken: _tokenExpiringAt(now.subtract(const Duration(minutes: 2))),
          currentToken: _tokenExpiringAt(now.add(const Duration(minutes: 4))),
          now: now,
        ),
        SocketOpenAction.reconnect,
      );
    },
  );

  test(
    'a token expiring before connection_init can arrive counts as expired',
    () {
      expect(
        socketOpenAction(
          sentToken: _tokenExpiringAt(now.add(const Duration(seconds: 2))),
          currentToken: _tokenExpiringAt(now.add(const Duration(minutes: 5))),
          now: now,
        ),
        SocketOpenAction.reconnect,
      );
    },
  );

  test('without a live token the socket waits for the next refresh', () {
    final expired = _tokenExpiringAt(now.subtract(const Duration(minutes: 1)));
    expect(
      socketOpenAction(sentToken: expired, currentToken: expired, now: now),
      SocketOpenAction.awaitLiveToken,
    );
    expect(
      socketOpenAction(sentToken: expired, currentToken: null, now: now),
      SocketOpenAction.awaitLiveToken,
    );
  });

  test('a connect without a token is left to the visitor-bind path', () {
    expect(
      socketOpenAction(sentToken: null, currentToken: 'x', now: now),
      SocketOpenAction.keep,
    );
    expect(
      socketOpenAction(sentToken: '', currentToken: 'x', now: now),
      SocketOpenAction.keep,
    );
  });
}
