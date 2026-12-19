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
import '../../../utils/native_page_decoder.dart';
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

/// Memory cap on one strip, in source pixels, applied only when Split tall
/// images is on.
///
/// "Two screens" is measured on screen, not in source pixels: for a typical
/// page (source about as wide as the screen in device pixels) two screens are
/// 4000-6000 source rows and this cap never applies. It only bites on sources
/// much wider than the screen, e.g. a 4000 px wide page drawn 400 dp wide,
/// where two screens would be 16000 rows (~256 MB RGBA per strip). Strips are
/// never downscaled, so the cap is what keeps such pages within the memory
/// budget the setting promises.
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

const _autoCropWholePageBudget = 64 * 1024 * 1024;

/// Animated pages stay whole; small Auto-crop pages do too unless low on RAM.
bool tallPageShouldCut({
  required ui.Size size,
  required bool isAnimated,
  required bool cropBorders,
  required bool lowRam,
}) {
  if (isAnimated) return false;
  if (cropBorders &&
      !lowRam &&
      size.width * size.height * 4 <= _autoCropWholePageBudget) {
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
  _TallPageSource(
    this.path,
    this.cacheKey,
    this.size,
    this.stripHeight,
    this.textureLimit,
    this.onPermanentFailure,
  );

  final String path;
  final String cacheKey;
  final ui.Size size;
  final int stripHeight;
  final int? textureLimit;
  final VoidCallback onPermanentFailure;
  Future<List<_StripPixels>>? _fallback;
  bool _nativeFailedPermanently = false;
  bool _disposed = false;

  int get count => (size.height / stripHeight).ceil();
  int heightAt(int index) =>
      math.min(stripHeight, size.height.toInt() - index * stripHeight);

  Future<ui.Image> pixels(int index) async {
    if (_disposed) throw StateError('Page has been released');
    if (NativePageDecoder.isSupported && !_nativeFailedPermanently) {
      try {
        final image = await NativePageDecoder.decodeStrip(
          path: path,
          top: index * stripHeight,
          height: heightAt(index),
          expectedWidth: size.width.toInt(),
          textureLimit: textureLimit,
        );
        if (image != null) return image;
      } on NativeStripException catch (e) {
        if (!e.permanent) rethrow;
        _nativeFailedPermanently = true;
        onPermanentFailure();
        throw StateError('Native strip decode failed');
      }
    }
    if (_disposed) throw StateError('Page has been released');
    final strips = await (_fallback ??= compute(_cutStrips, (
      path,
      stripHeight,
    )));
    return _uploadStrip(strips[index]);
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

  void dispose() {
    _disposed = true;
    _fallback = null;
  }
}

class SafeOneFrameImageStreamCompleter extends ImageStreamCompleter {
  SafeOneFrameImageStreamCompleter(
    Future<ImageInfo> image, {
    InformationCollector? informationCollector,
  }) {
    image.then<void>(
      (info) {
        if (_disposed) {
          info.dispose();
        } else {
          setImage(info);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (_disposed) return;
        reportError(
          context: ErrorDescription('resolving a single-frame image stream'),
          exception: error,
          stack: stack,
          informationCollector: informationCollector,
          silent: true,
        );
      },
    );
  }

  bool _disposed = false;

  @override
  void onDisposed() {
    _disposed = true;
    super.onDisposed();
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

class TallPageImage extends HookWidget {
  const TallPageImage({
    super.key,
    required this.cacheKey,
    required this.filePath,
    required this.limit,
    required this.cutToScreens,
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

  /// GPU texture limit, or null when the device has none worth cutting for.
  final int? limit;

  /// Split tall images setting: also cut pages taller than two screens.
  final bool cutToScreens;

  final bool cropBorders;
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
      final intrinsic = await tallPageIntrinsicSize(path);
      final lowRam =
          intrinsic == null ? false : await NativePageDecoder.isLowRam();
      return (path: path, intrinsic: intrinsic, lowRam: lowRam);
    }, [cacheKey]);
    final snapshot = useFuture(future);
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
            cutToScreens: cutToScreens,
          );
    final cut =
        intrinsic != null &&
        stripHeight != null &&
        tallPageShouldCut(
          size: intrinsic.size,
          isAnimated: intrinsic.isAnimated,
          cropBorders: cropBorders,
          lowRam: data?.lowRam ?? false,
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
        () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) failed.value = true;
        }),
      );
    }, [data?.path, stripHeight, cut]);
    useEffect(() => source?.dispose, [source]);
    final ready = useState(false);
    useEffect(() {
      ready.value = false;
      failed.value = false;
      return null;
    }, [source]);
    if (snapshot.connectionState != ConnectionState.done) return placeholder;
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
