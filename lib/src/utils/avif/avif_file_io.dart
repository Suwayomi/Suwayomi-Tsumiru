// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'avif_codec.dart';
import 'avif_header.dart';

const avifPageMaxPixels = 64000000;
const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const _transcoderChannel = MethodChannel('tsumiru/image_transcoder');
final _inFlightFileTranscodes = <String, Future<void>>{};
Future<void>? _avifDecodeCleanup;

Future<bool> transcodeAvifToJpeg(String src, String dst, int maxPixels) async {
  try {
    return await _transcoderChannel.invokeMethod<bool>('transcodeAvif', {
          'src': src,
          'dst': dst,
          'maxPixels': maxPixels,
        }) ==
        true;
  } catch (_) {
    return false;
  }
}

Future<void> transcodeAvifInFlight(
  String path,
  Future<void> Function() transcode,
) {
  return _inFlightFileTranscodes[path] ??= transcode().whenComplete(() {
    _inFlightFileTranscodes.remove(path);
  });
}

Future<Directory> _avifDecodeDirectory() async {
  final dir = Directory(
    p.join((await getTemporaryDirectory()).path, 'tsumiru_avif'),
  );
  await (_avifDecodeCleanup ??= dir.delete(recursive: true).then(
    (_) {},
    onError: (_) {},
  ));
  return dir.create(recursive: true);
}

Future<File> androidDecodableFile(File file) async {
  if (!Platform.isAndroid || !await isAvifFile(file)) return file;
  try {
    final stat = await file.stat();
    final name = md5
        .convert(
          utf8.encode(
            '${file.path}|${stat.size}|${stat.modified.microsecondsSinceEpoch}',
          ),
        )
        .toString();
    final dir = await _avifDecodeDirectory();
    final jpeg = File(p.join(dir.path, '$name.jpg'));
    await transcodeAvifInFlight(jpeg.path, () async {
      if (!await jpeg.exists()) {
        await transcodeAvifToJpeg(file.path, jpeg.path, avifPageMaxPixels);
      }
    });
    return await jpeg.exists() ? jpeg : file;
  } catch (_) {
    return file;
  }
}

Future<bool> transcodeAvifFileToPng(File file) async {
  final before = await _statOrNull(file);
  if (before == null) return true;
  if (!await isAvifFile(file)) return true;
  if (before.size > avifMaxEncodedBytes) return false;
  final original = await file.readAsBytes();
  final converted = await normalizeAvifBytes(original);
  if (identical(converted, original) || !_isPng(converted)) return false;

  final temp = File(
    '${file.path}.tsumiru-avif-'
    '${DateTime.now().microsecondsSinceEpoch}-${_tempNonce++}.tmp',
  );
  try {
    await temp.writeAsBytes(converted, flush: true);
    // A cache refresh can replace the file during decode.
    final current = await _statOrNull(file);
    if (current == null || !sameFileStat(before, current)) {
      await temp.delete();
      return false;
    }
    await temp.rename(file.path);
  } catch (_) {
    try {
      await temp.delete();
    } catch (_) {}
    return false;
  }
  return true;
}

int _tempNonce = 0;

Future<FileStat?> _statOrNull(File file) async {
  try {
    return await file.stat();
  } catch (_) {
    return null;
  }
}

Future<bool> isAvifFile(File file) async {
  try {
    if (await file.length() < 12) return false;
    final header = await file
        .openRead(0, avifHeaderProbeBytes)
        .expand((chunk) => chunk)
        .toList();
    return isAvifHeader(header);
  } catch (_) {
    return false;
  }
}

bool sameFileStat(FileStat before, FileStat after) =>
    before.size == after.size &&
    before.modified == after.modified &&
    before.changed == after.changed;

bool _isPng(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) return false;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return false;
  }
  return true;
}
