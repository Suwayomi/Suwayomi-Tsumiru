import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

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
