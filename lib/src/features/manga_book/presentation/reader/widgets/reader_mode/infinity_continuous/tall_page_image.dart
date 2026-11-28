import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../../../../../../../utils/avif/avif_codec.dart';
import 'measure_size.dart';

const _stripChannel = MethodChannel('tsumiru/page_strips');
int _nextStripOwner = 0;

Future<ui.Size> tallPageIntrinsicSize(String path) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await normalizeAvifBytes(await File(path).readAsBytes()),
  );
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      return ui.Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

/// Memory cap on one strip, in source pixels, applied only when Split tall
/// images is on.
///
/// "Two screens" is measured on screen, not in source pixels: for a typical
/// page (source about as wide as the screen in device pixels) two screens are
/// 4000-6000 source rows and this cap never applies. It only bites on sources
/// much wider than the screen, e.g. a 4000 px wide page drawn 400 dp wide,
/// where two screens would be 16000 rows (~256 MB RGBA per strip, more while
/// Android copies it to Dart). Strips are never downscaled, so the cap is what
/// keeps such pages within the memory budget the setting promises.
const tallPageMaxStripHeight = 8192;

/// Floor for two-screen strips, so a tiny viewport cannot produce slivers.
const _minStripHeight = 512;

/// Width the page is drawn at, in logical pixels.
double tallPageDisplayWidth({
  required ui.Size source,
  required double crossAxisExtent,
  required bool horizontal,
  required bool naturalSize,
}) {
  if (horizontal) {
    final height = naturalSize
        ? math.min(crossAxisExtent, source.height)
        : crossAxisExtent;
    return height * source.width / source.height;
  }
  return naturalSize
      ? math.min(crossAxisExtent, source.width)
      : crossAxisExtent;
}

/// Strip height in source pixels for a page, or null when it is shown whole.
///
/// [textureLimit] is the GPU texture limit, or null when the GPU takes any
/// height. [cutToScreens] is the Split tall images setting.
///
/// * Setting off: only correctness matters. A page over the texture limit is
///   cut so every strip fits in one texture, using strips as tall as the limit
///   allows (no memory cap). Without a limit, or under it, the page is shown
///   whole.
/// * Setting on: memory matters too. A page drawn taller than two viewports is
///   cut so no strip covers more than two screens, still within the texture
///   limit and within [tallPageMaxStripHeight].
///
/// In both cases strips keep the source resolution, and the page is split into
/// the fewest strips that fit, all of the same height, so the last one is never
/// a thin leftover.
int? tallPageStripHeight({
  required ui.Size source,
  required double displayWidth,
  required double viewportHeight,
  required int? textureLimit,
  required bool cutToScreens,
}) {
  if (source.width <= 0 ||
      source.height <= 0 ||
      displayWidth <= 0 ||
      viewportHeight <= 0) {
    return null;
  }
  int maxStripHeight;
  if (cutToScreens) {
    maxStripHeight = (2 * viewportHeight * source.width / displayWidth)
        .floor()
        .clamp(_minStripHeight, tallPageMaxStripHeight);
    if (textureLimit != null) {
      maxStripHeight = math.min(maxStripHeight, textureLimit);
    }
  } else {
    if (textureLimit == null) return null;
    maxStripHeight = textureLimit;
  }
  if (source.height <= maxStripHeight) return null;
  final stripCount = (source.height / maxStripHeight).ceil();
  return (source.height / stripCount).ceil();
}

class _StripPixels {
  const _StripPixels(this.rgba, this.width, this.height);

  final Uint8List rgba;
  final int width;
  final int height;
}

/// Desktop/iOS (and Android decoder failure) path: one full decode cut into
/// strips at the source resolution.
List<_StripPixels> _cutStrips((String, int) request) {
  final (path, stripHeight) = request;
  final bytes = File(path).readAsBytesSync();
  final decoded = img.decodeImage(normalizeAvifBytesSync(bytes));
  if (decoded == null) throw StateError('Cannot decode page');
  return [
    for (var y = 0; y < decoded.height; y += stripHeight)
      _StripPixels(
        img
            .copyCrop(
              decoded,
              x: 0,
              y: y,
              width: decoded.width,
              height: math.min(stripHeight, decoded.height - y),
            )
            .getBytes(order: img.ChannelOrder.rgba),
        decoded.width,
        math.min(stripHeight, decoded.height - y),
      ),
  ];
}

class _TallPageSource {
  _TallPageSource(this.path, this.cacheKey, this.size, this.stripHeight);

  final String path;
  final String cacheKey;
  final ui.Size size;
  final int stripHeight;
  final String owner = '${_nextStripOwner++}';
  Future<List<_StripPixels>>? _fallback;
  final _decodedStrips = <int>{};
  bool _nativeFailed = false;
  bool _disposed = false;

  int get count => (size.height / stripHeight).ceil();
  int heightAt(int index) =>
      math.min(stripHeight, size.height.toInt() - index * stripHeight);

  Future<_StripPixels> pixels(int index) async {
    if (_disposed) throw StateError('Page has been released');
    if (defaultTargetPlatform == TargetPlatform.android && !_nativeFailed) {
      try {
        final result = await _stripChannel
            .invokeMapMethod<String, dynamic>('decodeStrip', {
              'path': path,
              'owner': owner,
              'top': index * stripHeight,
              'height': heightAt(index),
            });
        final pixels = _StripPixels(
          result!['rgba'] as Uint8List,
          result['width'] as int,
          result['height'] as int,
        );
        if (pixels.width != size.width ||
            pixels.height != heightAt(index) ||
            pixels.rgba.length != pixels.width * pixels.height * 4) {
          throw StateError('Invalid strip dimensions');
        }
        _decodedStrips.add(index);
        if (_decodedStrips.length == count) _releaseNative();
        return pixels;
      } catch (_) {
        _nativeFailed = true;
        _releaseNative();
      }
    }
    if (_disposed) throw StateError('Page has been released');
    final strips = await (_fallback ??= compute(_cutStrips, (
      path,
      stripHeight,
    )));
    return strips[index];
  }

  void _releaseNative() {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(
      _stripChannel
          .invokeMethod<void>('release', {'path': path, 'owner': owner})
          .catchError((Object _) {}),
    );
  }

  void dispose() {
    _disposed = true;
    _fallback = null;
    _releaseNative();
  }
}

@immutable
class _StripImageProvider extends ImageProvider<_StripImageProvider> {
  const _StripImageProvider(this.source, this.index);

  final _TallPageSource source;
  final int index;

  @override
  Future<_StripImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _StripImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(key._load());

  Future<ImageInfo> _load() async {
    final pixels = await source.pixels(index);
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels.rgba,
      pixels.width,
      pixels.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return ImageInfo(image: await completer.future);
  }

  @override
  bool operator ==(Object other) =>
      other is _StripImageProvider &&
      source.cacheKey == other.source.cacheKey &&
      source.stripHeight == other.source.stripHeight &&
      index == other.index;

  @override
  int get hashCode => Object.hash(source.cacheKey, index, source.stripHeight);
}

class TallPageImage extends HookWidget {
  const TallPageImage({
    super.key,
    required this.cacheKey,
    required this.filePath,
    required this.limit,
    required this.cutToScreens,
    required this.crossAxisExtent,
    required this.horizontal,
    required this.naturalSize,
    required this.placeholder,
    required this.onSize,
    required this.fallback,
  });

  final String cacheKey;
  final Future<String> Function() filePath;

  /// GPU texture limit, or null when the device has none worth cutting for.
  final int? limit;

  /// Split tall images setting: also cut pages taller than two screens.
  final bool cutToScreens;
  final double crossAxisExtent;
  final bool horizontal;
  final bool naturalSize;
  final Widget placeholder;
  final ValueChanged<Size> onSize;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final future = useMemoized(() async {
      final path = await filePath();
      return (path: path, size: await tallPageIntrinsicSize(path));
    }, [cacheKey]);
    final snapshot = useFuture(future);
    final data = snapshot.data;
    final width = data == null
        ? 0.0
        : tallPageDisplayWidth(
            source: data.size,
            crossAxisExtent: crossAxisExtent,
            horizontal: horizontal,
            naturalSize: naturalSize,
          );
    final stripHeight = data == null
        ? null
        : tallPageStripHeight(
            source: data.size,
            displayWidth: width,
            viewportHeight: MediaQuery.sizeOf(context).height,
            textureLimit: limit,
            cutToScreens: cutToScreens,
          );
    final source = useMemoized(
      () => data == null || stripHeight == null
          ? null
          : _TallPageSource(data.path, cacheKey, data.size, stripHeight),
      [data?.path, stripHeight],
    );
    useEffect(() => source?.dispose, [source]);
    final ready = useState(false);
    useEffect(() {
      ready.value = false;
      return null;
    }, [source]);
    if (snapshot.connectionState != ConnectionState.done) return placeholder;
    if (source == null) return fallback;
    final column = SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < source.count; i++)
            SizedBox(
              width: width,
              height: width * source.heightAt(i) / source.size.width,
              child: _LazyStrip(
                image: _StripImageProvider(source, i),
                onFrame: () {
                  if (!ready.value && context.mounted) ready.value = true;
                },
              ),
            ),
        ],
      ),
    );
    final child = Stack(
      children: [
        Opacity(opacity: ready.value ? 1 : 0, child: column),
        if (!ready.value) Positioned.fill(child: placeholder),
      ],
    );
    return Center(
      child: ready.value ? MeasureSize(onChange: onSize, child: child) : child,
    );
  }
}

class _LazyStrip extends StatefulWidget {
  const _LazyStrip({required this.image, required this.onFrame});

  final ImageProvider image;
  final VoidCallback onFrame;

  @override
  State<_LazyStrip> createState() => _LazyStripState();
}

class _LazyStripState extends State<_LazyStrip> {
  ScrollPosition? _position;
  bool _nearViewport = false;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (_position != position) {
      _position?.removeListener(_schedule);
      _position = position;
      position?.addListener(_schedule);
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final viewport = box == null ? null : RenderAbstractViewport.maybeOf(box);
      final position = _position;
      if (box is! RenderBox ||
          !box.hasSize ||
          viewport == null ||
          position == null) {
        return;
      }
      final start = viewport.getOffsetToReveal(box, 0).offset;
      final extent = position.axis == Axis.vertical
          ? box.size.height
          : box.size.width;
      final margin = position.viewportDimension;
      final near =
          start + extent >= position.pixels - margin &&
          start <= position.pixels + position.viewportDimension + margin;
      if (near == _nearViewport) return;
      // Drop a strip from the image cache once it leaves the window so only
      // the strips around the viewport stay decoded.
      if (!near) unawaited(widget.image.evict());
      setState(() => _nearViewport = near);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_schedule);
    if (_nearViewport) unawaited(widget.image.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    if (!_nearViewport) return const SizedBox.expand();
    return Image(
      image: widget.image,
      fit: BoxFit.fill,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, sync) {
        if (frame != null || sync) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onFrame();
          });
        }
        return child;
      },
      errorBuilder: (context, error, stack) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onFrame();
        });
        return const Center(child: Icon(Icons.broken_image_outlined));
      },
    );
  }
}
