import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'native_page_decoder.dart';

const _channel = MethodChannel('tsumiru/page_strips');

bool get isSupported => Platform.isAndroid;

int _stripCounter = 0;
bool _stripDirCleaned = false;
// Per-launch id so a second load starting during first-use cleanup keeps its own folder.
final _launchId = DateTime.now().microsecondsSinceEpoch;

Future<Directory> _stripDir() async {
  final cache = await getApplicationCacheDirectory();
  final dir = Directory('${cache.path}/tsumiru_strips/$_launchId');
  if (!await dir.exists()) await dir.create(recursive: true);
  if (!_stripDirCleaned) {
    _stripDirCleaned = true;
    await for (final entity in dir.parent.list()) {
      if (entity.path == dir.path) continue;
      if (entity is! Directory) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
  return dir;
}

Future<String> nextStripTempPath(String prefix) async {
  final dir = await _stripDir();
  return '${dir.path}/${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_stripCounter++}.rgba';
}

Future<({int width, int height, bool isAnimated})?> probe(String path) async {
  if (!isSupported) return null;
  try {
    final result = await _channel.invokeMapMethod<String, dynamic>('probe', {
      'path': path,
    });
    if (result == null) return null;
    return (
      width: result['width'] as int,
      height: result['height'] as int,
      isAnimated: result['isAnimated'] as bool,
    );
  } catch (_) {
    return null;
  }
}

Future<ui.Image?> decodeStrip({
  required String path,
  required int top,
  required int height,
  required int expectedWidth,
  required int? textureLimit,
}) async {
  if (!isSupported) return null;
  final outPath = await nextStripTempPath('strip');
  try {
    late final Map<String, dynamic> reply;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'decodeStripFile',
        {'path': path, 'outPath': outPath, 'top': top, 'height': height},
      );
      if (result == null) return null;
      reply = result;
    } on PlatformException catch (e) {
      throw NativeStripException(
        e.code,
        permanent: e.code == 'IMAGE_TOO_LARGE' || e.code == 'DECODE_FAILED',
      );
    }
    if (reply['width'] as int != expectedWidth) {
      throw const NativeStripException('DECODE_FAILED', permanent: true);
    }
    return await uploadRawRgbaFile(
      filePath: outPath,
      width: reply['width'] as int,
      height: reply['height'] as int,
      rowBytes: reply['rowBytes'] as int,
      textureLimit: textureLimit,
    );
  } finally {
    try {
      await File(outPath).delete();
    } catch (_) {}
  }
}

Future<ui.Image?> uploadRawRgbaFile({
  required String filePath,
  required int width,
  required int height,
  required int rowBytes,
  required int? textureLimit,
}) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(filePath);
  try {
    if (width <= 0 ||
        height <= 0 ||
        rowBytes < width * 4 ||
        buffer.length != rowBytes * height) {
      throw const NativeStripException('DECODE_FAILED', permanent: true);
    }
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      rowBytes: rowBytes,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      var targetWidth = width;
      var targetHeight = height;
      if (textureLimit != null && width > textureLimit) {
        targetWidth = textureLimit;
        targetHeight = (height * textureLimit / width).round().clamp(1, height);
      }
      final codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<void> clearMemoryCache() async {
  if (!isSupported) return;
  try {
    await _channel.invokeMethod<void>('clearMemoryCache');
  } catch (_) {}
}

Future<bool> isLowRam() async {
  if (!isSupported) return false;
  try {
    return await _channel.invokeMethod<bool>('isLowRam') ?? false;
  } catch (_) {
    return false;
  }
}
