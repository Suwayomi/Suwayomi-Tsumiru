import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../../utils/avif/avif_native_io.dart';
import '../../../../../utils/texture_limit.dart';
import 'native_page_decoder.dart';
import 'native_page_ffi.dart';

const _channel = MethodChannel('tsumiru/page_strips');

const _ffiOk = 0;
const _ffiIoError = -1;
const _ffiDecodeFailed = -2;
const _ffiTooLarge = -3;

bool get isSupported =>
    Platform.isAndroid ||
    Platform.isIOS ||
    Platform.isMacOS ||
    Platform.isLinux ||
    Platform.isWindows;

bool _ffiUnavailable = false;

// Loads by absolute path from the bundle, so the bare-name lookup in the FFI resolves on Linux.
void _loadNativeLibrary() {
  AvifNative.instance;
}

int _stripCounter = 0;
bool _stripDirCleaned = false;
// Per-launch id so a second load starting during first-use cleanup keeps its own folder.
final _launchId = DateTime.now().microsecondsSinceEpoch;

Future<Directory> launchScratchDir() async {
  final cache = await getApplicationCacheDirectory();
  final dir = Directory(p.join(cache.path, 'tsumiru_strips', '$_launchId'));
  if (!await dir.exists()) await dir.create(recursive: true);
  if (!_stripDirCleaned) {
    _stripDirCleaned = true;
    await for (final entity in dir.parent.list()) {
      if (p.basename(entity.path) == '$_launchId') continue;
      if (entity is! Directory) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
  return dir;
}

Future<String> nextStripTempPath(String prefix) async {
  final dir = await launchScratchDir();
  return p.join(
    dir.path,
    '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_stripCounter++}.rgba',
  );
}

Future<({int width, int height, bool isAnimated})?> _ffiProbe(
  String path,
) async {
  if (_ffiUnavailable) return null;
  try {
    return await Isolate.run(() {
      _loadNativeLibrary();
      final cPath = path.toNativeUtf8();
      final width = calloc<Int32>();
      final height = calloc<Int32>();
      final animated = calloc<Int32>();
      try {
        if (pagesProbe(cPath, width, height, animated) != _ffiOk) return null;
        return (
          width: width.value,
          height: height.value,
          isAnimated: animated.value != 0,
        );
      } finally {
        calloc.free(cPath);
        calloc.free(width);
        calloc.free(height);
        calloc.free(animated);
      }
    });
  } on ArgumentError {
    _ffiUnavailable = true;
    return null;
  } catch (_) {
    return null;
  }
}

Future<({int width, int height, bool isAnimated})?> probe(String path) async {
  if (!isSupported) return null;
  if (!Platform.isAndroid) return _ffiProbe(path);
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

typedef _StripSize = ({int width, int height, int rowBytes});

Future<_StripSize?> _channelWriteStrip(
  String path,
  int top,
  int height,
  String outPath,
) async {
  final Map<String, dynamic> reply;
  try {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'decodeStripFile',
      {'path': path, 'outPath': outPath, 'top': top, 'height': height},
    );
    if (result == null) return null;
    reply = result;
  } on PlatformException catch (e) {
    throw NativeStripException(e.code);
  }
  return (
    width: reply['width'] as int,
    height: reply['height'] as int,
    rowBytes: reply['rowBytes'] as int,
  );
}

Future<_StripSize?> _ffiWriteStrip(
  String path,
  int top,
  int height,
  String outPath,
) async {
  if (_ffiUnavailable) return null;
  final ({int code, _StripSize size}) reply;
  try {
    reply = await Isolate.run(() {
      _loadNativeLibrary();
      final cPath = path.toNativeUtf8();
      final cOutPath = outPath.toNativeUtf8();
      final outWidth = calloc<Int32>();
      final outHeight = calloc<Int32>();
      final outRowBytes = calloc<Int32>();
      try {
        final code = pagesWriteStrip(
          cPath,
          top,
          height,
          cOutPath,
          outWidth,
          outHeight,
          outRowBytes,
        );
        return (
          code: code,
          size: (
            width: outWidth.value,
            height: outHeight.value,
            rowBytes: outRowBytes.value,
          ),
        );
      } finally {
        calloc.free(cPath);
        calloc.free(cOutPath);
        calloc.free(outWidth);
        calloc.free(outHeight);
        calloc.free(outRowBytes);
      }
    });
  } on ArgumentError {
    _ffiUnavailable = true;
    return null;
  }
  switch (reply.code) {
    case _ffiOk:
      return reply.size;
    case _ffiTooLarge:
      throw const NativeStripException('IMAGE_TOO_LARGE');
    case _ffiDecodeFailed:
      throw const NativeStripException('DECODE_FAILED');
    case _ffiIoError:
      throw const NativeStripException('IO_ERROR');
    default:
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
  if (!isSupported || (!Platform.isAndroid && _ffiUnavailable)) return null;
  final outPath = await nextStripTempPath('strip');
  try {
    final strip = Platform.isAndroid
        ? await _channelWriteStrip(path, top, height, outPath)
        : await _ffiWriteStrip(path, top, height, outPath);
    if (strip == null) return null;
    if (strip.width != expectedWidth) {
      throw const NativeStripException('DECODE_FAILED');
    }
    return await uploadRawRgbaFile(
      filePath: outPath,
      width: strip.width,
      height: strip.height,
      rowBytes: strip.rowBytes,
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
      throw const NativeStripException('DECODE_FAILED');
    }
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      rowBytes: rowBytes,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final target = textureLimitedSize(width, height, textureLimit);
      final codec = await descriptor.instantiateCodec(
        targetWidth: target?.width,
        targetHeight: target?.height,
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
  if (!Platform.isAndroid) {
    if (_ffiUnavailable) return;
    try {
      await Isolate.run(() {
        _loadNativeLibrary();
        pagesClear();
      });
    } on ArgumentError {
      _ffiUnavailable = true;
    } catch (_) {}
    return;
  }
  try {
    await _channel.invokeMethod<void>('clearMemoryCache');
  } catch (_) {}
}

Future<bool> isLowRam() async {
  if (!isSupported || !Platform.isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('isLowRam') ?? false;
  } catch (_) {
    return false;
  }
}

Future<bool> keepsPassedStrips() async {
  if (Platform.isIOS) return false;
  if (!Platform.isAndroid) return true;
  try {
    return await _channel.invokeMethod<bool>('keepsPassedStrips') ?? false;
  } catch (_) {
    return false;
  }
}
