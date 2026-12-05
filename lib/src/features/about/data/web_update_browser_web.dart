import 'dart:js_interop';

import 'package:web/web.dart' as web;

void Function() listenForWebUpdate(void Function() check) {
  final focus = ((web.Event event) {
    check();
  }).toJS;
  final visibility = ((web.Event event) {
    if (web.document.visibilityState == 'visible') check();
  }).toJS;
  web.window.addEventListener('focus', focus);
  web.document.addEventListener('visibilitychange', visibility);
  return () {
    web.window.removeEventListener('focus', focus);
    web.document.removeEventListener('visibilitychange', visibility);
  };
}

void reloadWebBuild() => web.window.location.reload();

const _hostedReloadFlagKey = 'tsumiru.hostedAuthReloaded';

bool reloadHostedSessionOnce() {
  try {
    final now = DateTime.now().millisecondsSinceEpoch;
    final raw = web.window.sessionStorage.getItem(_hostedReloadFlagKey);
    final last = raw == null ? null : int.tryParse(raw);
    if (last != null && now - last >= 0 && now - last < 60000) {
      return false;
    }
    web.window.sessionStorage.setItem(_hostedReloadFlagKey, '$now');
  } catch (_) {
    return false;
  }
  reloadWebBuild();
  return true;
}

Future<String?> readServedRevision() async {
  try {
    final response = await web.window
        .fetch(
          web.URL('revision', web.document.baseURI).href.toJS,
          web.RequestInit(cache: 'no-store'),
        )
        .toDart;
    if (response.status != 200) return null;
    return (await response.text().toDart).toDart.trim();
  } catch (_) {
    return null;
  }
}
