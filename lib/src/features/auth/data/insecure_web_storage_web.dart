// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:web/web.dart' as web;

// Plain localStorage is no weaker here: without crypto.subtle the secure plugin keeps its AES key next to its ciphertext anyway.
bool get needsInsecureWebStorage => !web.window.isSecureContext;

String _namespaced(String key) => 'tsumiru.insecure.$key';

String? readInsecureWebValue(String key) {
  try {
    return web.window.localStorage.getItem(_namespaced(key));
  } catch (_) {
    return null;
  }
}

bool writeInsecureWebValue(String key, String? value) {
  try {
    if (value == null) {
      web.window.localStorage.removeItem(_namespaced(key));
    } else {
      web.window.localStorage.setItem(_namespaced(key), value);
    }
    return true;
  } catch (_) {
    return false;
  }
}

bool removeInsecureWebValue(String key) {
  try {
    web.window.localStorage.removeItem(_namespaced(key));
    return true;
  } catch (_) {
    return false;
  }
}
