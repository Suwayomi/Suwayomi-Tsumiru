import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../../../../../../../utils/avif/avif_codec.dart';
import '../../../crop/crop_isolate.dart';
import '../../../utils/native_page_decoder.dart';
import '../../../utils/safe_one_frame_image_stream_completer.dart';
import 'measure_size.dart';

Future<({ui.Size size, bool isAnimated})?> tallPageIntrinsicSize(
  String path,
) async {
  final probed = await NativePageDecoder.probe(path);
  if (probed != null) {
    return (
      size: ui.Size(probed.width.toDouble(), probed.height.toDouble()),
      isAnimated: probed.isAnimated,
    );
  }
  final ui.ImmutableBuffer buffer;
  if (!kIsWeb && Platform.isLinux) {
    buffer = await ui.ImmutableBuffer.fromUint8List(
      await normalizeAvifBytes(await File(path).readAsBytes()),
    );
  } else {
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
  }
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final codec = await descriptor.instantiateCodec();
      final animated = codec.frameCount > 1;
      final size = ui.Size(
        descriptor.width.toDouble(),
        descriptor.height.toDouble(),
      );
      codec.dispose();
      return (size: size, isAnimated: animated);
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

// Strips are never downscaled, so this cap keeps very wide sources within memory.
const tallPageMaxStripHeight = 8192;

const _minStripHeight = 512;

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

// Equal-height strips avoid a thin last strip.
int? tallPageStripHeight({
  required ui.Size source,
  required double displayWidth,
  required double viewportHeight,
  required int? textureLimit,
}) {
  if (source.width <= 0 ||
      source.height <= 0 ||
      displayWidth <= 0 ||
      viewportHeight <= 0) {
    return null;
  }
  var maxStripHeight = (2 * viewportHeight * source.width / displayWidth)
      .floor()
      .clamp(_minStripHeight, tallPageMaxStripHeight);
  if (textureLimit != null) {
    maxStripHeight = math.min(maxStripHeight, textureLimit);
  }
  if (source.height <= maxStripHeight) return null;
  final stripCount = (source.height / maxStripHeight).ceil();
  return (source.height / stripCount).ceil();
}

const _autoCropWholePageBudget = 64 * 1024 * 1024;

bool tallPageShouldCut({
  required ui.Size size,
  required bool isAnimated,
  required bool cropBorders,
  required bool lowRam,
  required int? textureLimit,
}) {
  if (isAnimated) return false;
  if (cropBorders &&
      !lowRam &&
      size.width * size.height * 4 <= _autoCropWholePageBudget &&
      (textureLimit == null || size.height <= textureLimit)) {
    return false;
  }
  return true;
}

class _StripPixels {
  const _StripPixels(this.rgba, this.width, this.height);

  final Uint8List rgba;
  final int width;
  final int height;
}

// Used when the native decoder does not handle the format.
List<_StripPixels> _cutStrips((String, int) request) {
  final (path, stripHeight) = request;
  final bytes = File(path).readAsBytesSync();
  final decoded = img.decodeImage(normalizeAvifBytesSync(bytes));
  if (decoded == null) throw StateError('Cannot decode page');
  final strips = <_StripPixels>[];
  for (var y = 0; y < decoded.height; y += stripHeight) {
    final height = math.min(stripHeight, decoded.height - y);
    final rgba = img
        .copyCrop(decoded, x: 0, y: y, width: decoded.width, height: height)
        .getBytes(order: img.ChannelOrder.rgba);
    premultiplyRgba(rgba);
    strips.add(_StripPixels(rgba, decoded.width, height));
  }
  return strips;
}

class _TallPageSource {
  _TallPageSource(
    this.path,
    this.cacheKey,
    this.size,
    this.stripHeight,
    this.textureLimit,
    this.filePath,
    this.onPermanentFailure,
  );

  String path;
  final String cacheKey;
  final ui.Size size;
  final int stripHeight;
  final int? textureLimit;
  Future<String> Function()? filePath;
  VoidCallback? onPermanentFailure;
  Future<List<_StripPixels>>? _fallback;
  bool _disposed = false;

  int get count => (size.height / stripHeight).ceil();
  int heightAt(int index) =>
      math.min(stripHeight, size.height.toInt() - index * stripHeight);

  Future<ui.Image> pixels(int index) async {
    if (_disposed) throw StateError('Page has been released');
    try {
      await _ensureFile();
      if (_disposed) throw StateError('Page has been released');
      if (NativePageDecoder.isSupported) {
        final image = await NativePageDecoder.decodeStrip(
          path: path,
          top: index * stripHeight,
          height: heightAt(index),
          expectedWidth: size.width.toInt(),
          textureLimit: textureLimit,
        );
        if (image != null) return image;
      }
      if (_disposed) throw StateError('Page has been released');
      final strips = await (_fallback ??= compute(_cutStrips, (
        path,
        stripHeight,
      )));
      return await _uploadStrip(strips[index]);
    } catch (_) {
      if (!_disposed) {
        _pageProbes.remove(cacheKey);
        for (var i = 0; i < count; i++) {
          PaintingBinding.instance.imageCache
              .evict(_StripImageProvider(this, i));
        }
        onPermanentFailure?.call();
        dispose();
      }
      rethrow;
    }
  }

  Future<ui.Image> _uploadStrip(_StripPixels strip) async {
    final tmp = await nextStripTempPath('dart_strip');
    try {
      await File(tmp).writeAsBytes(strip.rgba, flush: true);
      final image = await uploadRawRgbaFile(
        filePath: tmp,
        width: strip.width,
        height: strip.height,
        rowBytes: strip.width * 4,
        textureLimit: textureLimit,
      );
      if (image == null) throw StateError('Cannot upload strip');
      return image;
    } finally {
      try {
        await File(tmp).delete();
      } catch (_) {}
    }
  }

  Future<void> _ensureFile() async {
    if (await File(path).exists()) return;
    if (_disposed) throw StateError('Page has been released');
    _pageProbes.remove(cacheKey);
    path = await filePath!();
  }

  void dispose() {
    _disposed = true;
    _fallback = null;
    filePath = null;
    onPermanentFailure = null;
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
  ) => SafeOneFrameImageStreamCompleter(key._load());

  Future<ImageInfo> _load() async =>
      ImageInfo(image: await source.pixels(index));

  @override
  bool operator ==(Object other) =>
      other is _StripImageProvider &&
      source.cacheKey == other.source.cacheKey &&
      source.stripHeight == other.source.stripHeight &&
      index == other.index;

  @override
  int get hashCode => Object.hash(source.cacheKey, index, source.stripHeight);
}

typedef _PageProbe = ({
  String path,
  ({ui.Size size, bool isAnimated})? intrinsic,
  bool lowRam,
  bool keepStrips,
});

final _pageProbes = <String, _PageProbe>{};
final _keptStrips = <_StripImageProvider>{};
var _openReaders = 0;

void _releaseStrip(_StripImageProvider image, {required bool keep}) {
  final cache = PaintingBinding.instance.imageCache;
  if (!keep || !cache.statusForKey(image).keepAlive) {
    cache.evict(image);
  } else {
    _keptStrips.add(image);
  }
}

void tallPageEvictKept() {
  final cache = PaintingBinding.instance.imageCache;
  _keptStrips.removeWhere((strip) {
    if (cache.statusForKey(strip).live) return false;
    cache.evict(strip);
    return true;
  });
}

void tallPageReaderOpened() {
  _openReaders++;
}

void tallPageReaderClosed() {
  if (--_openReaders > 0) return;
  tallPageEvictKept();
  _keptStrips.clear();
  _pageProbes.clear();
}

Future<_PageProbe> _probeTallPage(
  String cacheKey,
  Future<String> Function() filePath,
) async {
  final path = await filePath();
  final intrinsic = await tallPageIntrinsicSize(path);
  final lowRam =
      intrinsic == null ? false : await NativePageDecoder.isLowRam();
  final keepStrips =
      intrinsic == null ? false : await NativePageDecoder.keepsPassedStrips();
  final probe = (
    path: path,
    intrinsic: intrinsic,
    lowRam: lowRam,
    keepStrips: keepStrips,
  );
  if (intrinsic != null && _openReaders > 0) {
    _pageProbes[cacheKey] = probe;
  }
  return probe;
}

class TallPageImage extends HookWidget {
  const TallPageImage({
    super.key,
    required this.cacheKey,
    required this.filePath,
    required this.limit,
    required this.cropBorders,
    required this.crossAxisExtent,
    required this.horizontal,
    required this.naturalSize,
    required this.placeholder,
    required this.onSize,
    required this.fallback,
  });

  final String cacheKey;
  final Future<String> Function() filePath;

  final int? limit;

  final bool cropBorders;
  final double crossAxisExtent;
  final bool horizontal;
  final bool naturalSize;
  final Widget placeholder;
  final ValueChanged<Size> onSize;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final remembered = _pageProbes[cacheKey];
    final future = useMemoized(
      () => remembered == null ? _probeTallPage(cacheKey, filePath) : null,
      [cacheKey],
    );
    final snapshot = useFuture(future, initialData: remembered);
    final data = snapshot.data;
    final intrinsic = data?.intrinsic;
    final width = intrinsic == null
        ? 0.0
        : tallPageDisplayWidth(
            source: intrinsic.size,
            crossAxisExtent: crossAxisExtent,
            horizontal: horizontal,
            naturalSize: naturalSize,
          );
    final stripHeight = intrinsic == null
        ? null
        : tallPageStripHeight(
            source: intrinsic.size,
            displayWidth: width,
            viewportHeight: MediaQuery.sizeOf(context).height,
            textureLimit: limit,
          );
    final cut =
        intrinsic != null &&
        stripHeight != null &&
        tallPageShouldCut(
          size: intrinsic.size,
          isAnimated: intrinsic.isAnimated,
          cropBorders: cropBorders,
          lowRam: data?.lowRam ?? false,
          textureLimit: limit,
        );
    final failed = useState(false);
    final source = useMemoized(() {
      final path = data?.path;
      final resolved = intrinsic;
      final height = stripHeight;
      if (!cut || path == null || resolved == null || height == null) {
        return null;
      }
      return _TallPageSource(
        path,
        cacheKey,
        resolved.size,
        height,
        limit,
        filePath,
        () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) failed.value = true;
        }),
      );
    }, [data != null, stripHeight, cut]);
    useEffect(() => source?.dispose, [source]);
    final ready = useState(false);
    useEffect(() {
      ready.value = false;
      failed.value = false;
      return null;
    }, [source]);
    if (data == null && snapshot.connectionState != ConnectionState.done) {
      return placeholder;
    }
    if (!cut || failed.value || source == null) return fallback;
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
                keepStrips: data?.keepStrips ?? false,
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
    return Center(child: MeasureSize(onChange: onSize, child: child));
  }
}

class _LazyStrip extends StatefulWidget {
  const _LazyStrip({
    required this.image,
    required this.keepStrips,
    required this.onFrame,
  });

  final _StripImageProvider image;
  final bool keepStrips;
  final VoidCallback onFrame;

  @override
  State<_LazyStrip> createState() => _LazyStripState();
}

class _LazyStripState extends State<_LazyStrip> {
  ScrollPosition? _position;
  bool _nearViewport = false;
  bool _scheduled = false;

  @override
  void didUpdateWidget(covariant _LazyStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image && _nearViewport) {
      PaintingBinding.instance.imageCache.evict(oldWidget.image);
    }
  }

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
      if (!near) _releaseStrip(widget.image, keep: widget.keepStrips);
      setState(() => _nearViewport = near);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_schedule);
    if (_nearViewport) _releaseStrip(widget.image, keep: widget.keepStrips);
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
