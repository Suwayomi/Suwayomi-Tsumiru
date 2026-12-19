@DefaultAsset('package:tsumiru/tsumiru_pages')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

@Native<
  Int32 Function(Pointer<Utf8>, Pointer<Int32>, Pointer<Int32>, Pointer<Int32>)
>(symbol: 'tsumiru_pages_probe')
external int pagesProbe(
  Pointer<Utf8> path,
  Pointer<Int32> width,
  Pointer<Int32> height,
  Pointer<Int32> animated,
);

@Native<
  Int32 Function(
    Pointer<Utf8>,
    Int32,
    Int32,
    Pointer<Utf8>,
    Pointer<Int32>,
    Pointer<Int32>,
    Pointer<Int32>,
  )
>(symbol: 'tsumiru_pages_write_strip')
external int pagesWriteStrip(
  Pointer<Utf8> path,
  int top,
  int height,
  Pointer<Utf8> outPath,
  Pointer<Int32> outWidth,
  Pointer<Int32> outHeight,
  Pointer<Int32> outRowBytes,
);

@Native<Void Function()>(symbol: 'tsumiru_pages_clear')
external void pagesClear();
