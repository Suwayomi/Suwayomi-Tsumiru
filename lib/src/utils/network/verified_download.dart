// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class VerifiedDownloadCancelled implements Exception {
  const VerifiedDownloadCancelled();
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value ??= data;

  @override
  void close() {}
}

Future<String> sha256FileHex(File file) {
  final path = file.path;
  return Isolate.run(
    () async => (await sha256.bind(File(path).openRead()).first)
        .toString()
        .toLowerCase(),
  );
}

String normaliseSha256Hex(String digest) {
  final lower = digest.trim().toLowerCase();
  return lower.startsWith('sha256:') ? lower.substring(7) : lower;
}

Future<http.StreamedResponse> sendHttpsGetFollowingRedirects({
  required http.Client client,
  required Uri url,
  String? userAgent,
  Duration timeout = const Duration(seconds: 30),
  int maxRedirects = 10,
  void Function()? checkCancelled,
}) async {
  var current = url;
  for (var i = 0; i < maxRedirects; i++) {
    checkCancelled?.call();
    if (current.scheme != 'https') {
      throw StateError('Refusing non-HTTPS URL: $current');
    }
    final request = http.Request('GET', current)..followRedirects = false;
    if (userAgent != null) request.headers['User-Agent'] = userAgent;
    final streamed = await client.send(request).timeout(timeout);
    if (streamed.isRedirect) {
      await streamed.stream.drain<void>();
      final location = streamed.headers['location'];
      if (location == null) throw StateError('Redirect without location');
      current = current.resolve(location);
      continue;
    }
    return streamed;
  }
  throw StateError('Too many redirects');
}

Future<String> fetchHttpsText({
  required http.Client client,
  required Uri url,
  String? userAgent,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final res = await sendHttpsGetFollowingRedirects(
    client: client,
    url: url,
    userAgent: userAgent,
    timeout: timeout,
  );
  if (res.statusCode != 200) {
    await res.stream.drain<void>();
    throw StateError('HTTP ${res.statusCode} fetching $url');
  }
  return res.stream.bytesToString();
}

/// Resolves an archive entry path strictly inside [rootNorm], returning null on
/// traversal, drive letters, or NUL bytes, and empty string if it collapses to root.
String? resolveSafeArchiveEntryPath({
  required String rootNorm,
  required String rawName,
  String? stripLeadingDir,
}) {
  if (rawName.contains('\x00') || rawName.contains(':')) return null;
  var rel = rawName
      .replaceAll('\\', '/')
      .replaceFirst(RegExp(r'^(\./)+'), '')
      .replaceFirst(RegExp(r'^/+'), '');
  if (stripLeadingDir != null) {
    if (rel == stripLeadingDir || rel == '$stripLeadingDir/') return '';
    if (rel.startsWith('$stripLeadingDir/')) {
      rel = rel.substring(stripLeadingDir.length + 1);
    }
  }
  if (rel.isEmpty) return '';
  final target = p.normalize(p.join(rootNorm, rel));
  if (target == rootNorm) return '';
  if (!p.isWithin(rootNorm, target)) return null;
  return target;
}

class VerifiedDownloadTask {
  VerifiedDownloadTask({http.Client? client, this.userAgent})
      : _customClient = client;

  final http.Client? _customClient;
  final String? userAgent;
  bool _cancelled = false;
  SendPort? _workerCancelPort;

  void cancel() {
    _cancelled = true;
    _customClient?.close();
    _workerCancelPort?.send(true);
  }

  void _throwIfCancelled() {
    if (_cancelled) throw const VerifiedDownloadCancelled();
  }

  static const _timeout = Duration(seconds: 30);

  Future<File> downloadToFile({
    required Uri url,
    required File destination,
    required String expectedSha256,
    int? expectedSize,
    int maxBytes = 512 * 1024 * 1024,
    void Function(int received, int total)? onProgress,
  }) async {
    if (url.scheme != 'https') {
      throw StateError('Download URL must be https: $url');
    }
    if (expectedSize != null && (expectedSize <= 0 || expectedSize > maxBytes)) {
      throw StateError('Refusing asset of $expectedSize bytes');
    }
    final wantHash = normaliseSha256Hex(expectedSha256);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(wantHash)) {
      throw StateError('Invalid SHA-256 digest');
    }

    if (_customClient != null) {
      return _downloadInProcess(
        client: _customClient,
        url: url,
        destination: destination,
        wantHash: wantHash,
        expectedSize: expectedSize,
        maxBytes: maxBytes,
        userAgent: userAgent,
        isCancelled: () => _cancelled,
        onProgress: onProgress,
      );
    }

    return _downloadInIsolate(
      url: url,
      destination: destination,
      wantHash: wantHash,
      expectedSize: expectedSize,
      maxBytes: maxBytes,
      onProgress: onProgress,
    );
  }

  Future<File> _downloadInIsolate({
    required Uri url,
    required File destination,
    required String wantHash,
    required int? expectedSize,
    required int maxBytes,
    void Function(int received, int total)? onProgress,
  }) async {
    _throwIfCancelled();
    final receive = ReceivePort();
    final done = Completer<File>();

    receive.listen((message) {
      if (message is SendPort) {
        _workerCancelPort = message;
        if (_cancelled) message.send(true);
        return;
      }
      if (message == null) {
        if (!done.isCompleted) {
          done.completeError(
            _cancelled
                ? const VerifiedDownloadCancelled()
                : StateError('Download worker exited unexpectedly'),
          );
        }
        return;
      }
      if (message is List && message.isNotEmpty) {
        switch (message[0]) {
          case 'p':
            if (!_cancelled) {
              onProgress?.call(message[1] as int, message[2] as int);
            }
            return;
          case 'ok':
            if (!done.isCompleted) done.complete(File(message[1] as String));
            return;
          case 'cancelled':
            if (!done.isCompleted) {
              done.completeError(const VerifiedDownloadCancelled());
            }
            return;
          case 'err':
            if (!done.isCompleted) {
              final kind = message[1] as String;
              final detail = message[2] as String;
              done.completeError(
                kind == 'StateError' ? StateError(detail) : Exception(detail),
              );
            }
            return;
        }
      }
      if (!done.isCompleted) {
        if (_cancelled) {
          done.completeError(const VerifiedDownloadCancelled());
        } else {
          final desc = message is List && message.isNotEmpty
              ? '${message[0]}'
              : '$message';
          done.completeError(StateError(desc));
        }
      }
    });

    try {
      await Isolate.spawn(
        _downloadWorkerMain,
        (
          sendPort: receive.sendPort,
          url: url.toString(),
          destPath: destination.path,
          wantHash: wantHash,
          expectedSize: expectedSize,
          maxBytes: maxBytes,
          userAgent: userAgent,
        ),
        onError: receive.sendPort,
        onExit: receive.sendPort,
      );
      return await done.future;
    } finally {
      _workerCancelPort = null;
      receive.close();
    }
  }
}

typedef _DownloadWorkerArgs = ({
  SendPort sendPort,
  String url,
  String destPath,
  String wantHash,
  int? expectedSize,
  int maxBytes,
  String? userAgent,
});

Future<void> _downloadWorkerMain(_DownloadWorkerArgs args) async {
  final cancelPort = ReceivePort();
  final client = http.Client();
  var cancelled = false;
  cancelPort.listen((_) {
    cancelled = true;
    client.close();
  });
  args.sendPort.send(cancelPort.sendPort);

  const throttleMs = 80;
  var lastProgressMs = 0;
  final sw = Stopwatch()..start();
  try {
    final file = await _downloadInProcess(
      client: client,
      url: Uri.parse(args.url),
      destination: File(args.destPath),
      wantHash: args.wantHash,
      expectedSize: args.expectedSize,
      maxBytes: args.maxBytes,
      userAgent: args.userAgent,
      isCancelled: () => cancelled,
      onProgress: (received, total) {
        final now = sw.elapsedMilliseconds;
        final finished = total > 0 && received >= total;
        if (finished || now - lastProgressMs >= throttleMs) {
          lastProgressMs = now;
          args.sendPort.send(['p', received, total]);
        }
      },
    );
    args.sendPort.send(['ok', file.path]);
  } on VerifiedDownloadCancelled {
    args.sendPort.send(['cancelled']);
  } on StateError catch (e) {
    args.sendPort.send(['err', 'StateError', e.message]);
  } catch (e) {
    if (cancelled) {
      args.sendPort.send(['cancelled']);
    } else {
      args.sendPort.send(['err', e.runtimeType.toString(), e.toString()]);
    }
  } finally {
    cancelPort.close();
  }
}

Future<File> _downloadInProcess({
  required http.Client client,
  required Uri url,
  required File destination,
  required String wantHash,
  required int? expectedSize,
  required int maxBytes,
  required String? userAgent,
  required bool Function() isCancelled,
  void Function(int received, int total)? onProgress,
}) async {
  void throwIfCancelled() {
    if (isCancelled()) throw const VerifiedDownloadCancelled();
  }

  final part = File(
    '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.part',
  );
  await destination.parent.create(recursive: true);

  var ok = false;
  try {
    final body = await sendHttpsGetFollowingRedirects(
      client: client,
      url: url,
      userAgent: userAgent,
      timeout: VerifiedDownloadTask._timeout,
      checkCancelled: throwIfCancelled,
    );
    if (body.statusCode != 200) {
      await body.stream.drain<void>();
      throw StateError('Download failed: HTTP ${body.statusCode}');
    }

    final reportedTotal = expectedSize ?? body.contentLength ?? 0;
    final limit = expectedSize ?? maxBytes;
    final output = part.openWrite();
    final digests = _DigestSink();
    final hash = sha256.startChunkedConversion(digests);
    var received = 0;
    try {
      await for (final chunk in body.stream.timeout(
        VerifiedDownloadTask._timeout,
      )) {
        throwIfCancelled();
        received += chunk.length;
        if (received > limit) {
          throw StateError('Download grew past allowed size');
        }
        hash.add(chunk);
        output.add(chunk);
        onProgress?.call(received, reportedTotal);
      }
      throwIfCancelled();
      hash.close();
      await output.close();
    } catch (_) {
      hash.close();
      await output.close();
      rethrow;
    }

    if (expectedSize != null && received != expectedSize) {
      throw StateError('Size mismatch: got $received, want $expectedSize');
    }
    final actual = digests.value.toString().toLowerCase();
    if (actual != wantHash) {
      throw StateError('Digest mismatch');
    }
    File renamed;
    try {
      renamed = await part.rename(destination.path);
    } on FileSystemException {
      if (await destination.exists()) {
        await destination.delete();
      }
      renamed = await part.rename(destination.path);
    }
    ok = true;
    return renamed;
  } catch (_) {
    if (isCancelled()) throw const VerifiedDownloadCancelled();
    rethrow;
  } finally {
    if (!ok) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
    }
    client.close();
  }
}
