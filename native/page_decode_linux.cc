// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include <avif/avif.h>
#include <png.h>
#include <turbojpeg.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <vector>

#include "page_decode.h"
#include "page_sniff.h"

namespace tsumiru {

namespace {

struct TurboJpegHandle {
  tjhandle handle = nullptr;
  TurboJpegHandle() : handle(tjInitDecompress()) {}
  ~TurboJpegHandle() {
    if (handle != nullptr) {
      tjDestroy(handle);
    }
  }
  TurboJpegHandle(const TurboJpegHandle&) = delete;
  TurboJpegHandle& operator=(const TurboJpegHandle&) = delete;
};

DecodeStatus JpegHeader(const std::vector<uint8_t>& bytes, TurboJpegHandle& tj, int32_t& width, int32_t& height) {
  if (tj.handle == nullptr) {
    return DecodeStatus::decode_failed;
  }
  if (!JpegOrientationIsUpright(bytes)) {
    return DecodeStatus::unsupported;
  }
  int subsamp = 0;
  int colorspace = 0;
  if (tjDecompressHeader3(tj.handle, bytes.data(), static_cast<unsigned long>(bytes.size()), &width, &height,
                          &subsamp, &colorspace) != 0 ||
      width <= 0 || height <= 0) {
    return DecodeStatus::decode_failed;
  }
  if (colorspace == TJCS_CMYK || colorspace == TJCS_YCCK) {
    return DecodeStatus::unsupported;
  }
  return DecodeStatus::ok;
}

DecodeStatus DecodeJpeg(const std::vector<uint8_t>& bytes, int64_t max_bytes, DecodedPage& out) {
  TurboJpegHandle tj;
  int32_t width = 0;
  int32_t height = 0;
  const DecodeStatus header = JpegHeader(bytes, tj, width, height);
  if (header != DecodeStatus::ok) {
    return header;
  }
  if (static_cast<int64_t>(width) * height * 4 > max_bytes) {
    return DecodeStatus::too_large;
  }
  out.width = width;
  out.height = height;
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  if (tjDecompress2(tj.handle, bytes.data(), static_cast<unsigned long>(bytes.size()), out.rgba.data(), width, 0,
                    height, TJPF_RGBA, 0) != 0 && tjGetErrorCode(tj.handle) != TJERR_WARNING) {
    return DecodeStatus::decode_failed;
  }
  return DecodeStatus::ok;
}

struct PngImage {
  png_image image;
  PngImage() : image() { image.version = PNG_IMAGE_VERSION; }
  ~PngImage() { png_image_free(&image); }
  PngImage(const PngImage&) = delete;
  PngImage& operator=(const PngImage&) = delete;
};

DecodeStatus PngHeader(const std::string& path, PngImage& png) {
  if (png_image_begin_read_from_file(&png.image, path.c_str()) == 0) {
    return DecodeStatus::decode_failed;
  }
  return DecodeStatus::ok;
}

DecodeStatus DecodePng(const std::string& path, int64_t max_bytes, DecodedPage& out) {
  if (PngIsAnimated(path)) {
    return DecodeStatus::unsupported;
  }
  PngImage png;
  const DecodeStatus header = PngHeader(path, png);
  if (header != DecodeStatus::ok) {
    return header;
  }
  const int32_t width = static_cast<int32_t>(png.image.width);
  const int32_t height = static_cast<int32_t>(png.image.height);
  if (static_cast<int64_t>(width) * height * 4 > max_bytes) {
    return DecodeStatus::too_large;
  }
  png.image.format = PNG_FORMAT_RGBA;
  out.width = width;
  out.height = height;
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  if (png_image_finish_read(&png.image, nullptr, out.rgba.data(), width * 4, nullptr) == 0) {
    return DecodeStatus::decode_failed;
  }
  for (size_t i = 0; i + 3 < out.rgba.size(); i += 4) {
    const uint32_t alpha = out.rgba[i + 3];
    for (size_t c = 0; c < 3; ++c) {
      out.rgba[i + c] = static_cast<uint8_t>((out.rgba[i + c] * alpha + 127) / 255);
    }
  }
  return DecodeStatus::ok;
}

struct AvifDecoderHandle {
  std::unique_ptr<avifDecoder, void (*)(avifDecoder*)> decoder;
  AvifDecoderHandle() : decoder(avifDecoderCreate(), avifDecoderDestroy) {}
};

bool AvifHasTransform(const avifImage* image) {
  return (image->transformFlags & (AVIF_TRANSFORM_IROT | AVIF_TRANSFORM_IMIR | AVIF_TRANSFORM_CLAP)) != 0;
}

DecodeStatus AvifHeader(const std::vector<uint8_t>& bytes, AvifDecoderHandle& handle, int32_t& width,
                        int32_t& height, bool& animated) {
  avifDecoder* decoder = handle.decoder.get();
  if (decoder == nullptr || avifDecoderSetIOMemory(decoder, bytes.data(), bytes.size()) != AVIF_RESULT_OK ||
      avifDecoderParse(decoder) != AVIF_RESULT_OK || decoder->image == nullptr) {
    return DecodeStatus::decode_failed;
  }
  const avifImage* image = decoder->image;
  if (image->width == 0 || image->height == 0 || image->width > INT32_MAX || image->height > INT32_MAX) {
    return DecodeStatus::decode_failed;
  }
  if (AvifHasTransform(image)) {
    return DecodeStatus::unsupported;
  }
  width = static_cast<int32_t>(image->width);
  height = static_cast<int32_t>(image->height);
  animated = decoder->imageCount > 1;
  return DecodeStatus::ok;
}

DecodeStatus DecodeAvif(const std::vector<uint8_t>& bytes, int64_t max_bytes, DecodedPage& out) {
  AvifDecoderHandle handle;
  int32_t width = 0;
  int32_t height = 0;
  bool animated = false;
  const DecodeStatus header = AvifHeader(bytes, handle, width, height, animated);
  if (header != DecodeStatus::ok) {
    return header;
  }
  if (static_cast<int64_t>(width) * height * 4 > max_bytes) {
    return DecodeStatus::too_large;
  }
  if (avifDecoderNextImage(handle.decoder.get()) != AVIF_RESULT_OK) {
    return DecodeStatus::decode_failed;
  }
  const avifImage* image = handle.decoder->image;
  if (image == nullptr || AvifHasTransform(image)) {
    return DecodeStatus::unsupported;
  }
  out.width = width;
  out.height = height;
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  avifRGBImage rgb;
  avifRGBImageSetDefaults(&rgb, image);
  rgb.format = AVIF_RGB_FORMAT_RGBA;
  rgb.depth = 8;
  rgb.alphaPremultiplied = AVIF_TRUE;
  rgb.pixels = out.rgba.data();
  rgb.rowBytes = static_cast<uint32_t>(width) * 4;
  if (avifImageYUVToRGB(image, &rgb) != AVIF_RESULT_OK) {
    return DecodeStatus::decode_failed;
  }
  return DecodeStatus::ok;
}

}  // namespace

DecodeStatus probe_page(const std::string& path, int32_t& width, int32_t& height, bool& animated) {
  Format format = Format::other;
  DecodeStatus status = SniffFormat(path, format);
  if (status != DecodeStatus::ok) {
    return status;
  }
  animated = false;
  if (format == Format::png) {
    PngImage png;
    status = PngHeader(path, png);
    if (status == DecodeStatus::ok) {
      width = static_cast<int32_t>(png.image.width);
      height = static_cast<int32_t>(png.image.height);
      animated = PngIsAnimated(path);
    }
    return status;
  }
  if (format == Format::other) {
    return DecodeStatus::unsupported;
  }
  std::vector<uint8_t> bytes;
  status = ReadFile(path, bytes);
  if (status != DecodeStatus::ok) {
    return status;
  }
  if (format == Format::jpeg) {
    TurboJpegHandle tj;
    return JpegHeader(bytes, tj, width, height);
  }
  if (format == Format::webp) {
    return WebpInfo(bytes, width, height, animated);
  }
  AvifDecoderHandle handle;
  return AvifHeader(bytes, handle, width, height, animated);
}

DecodeStatus decode_page(const std::string& path, int64_t max_bytes, DecodedPage& out) {
  Format format = Format::other;
  DecodeStatus status = SniffFormat(path, format);
  if (status != DecodeStatus::ok) {
    return status;
  }
  if (format == Format::png) {
    return DecodePng(path, max_bytes, out);
  }
  if (format == Format::other) {
    return DecodeStatus::unsupported;
  }
  std::vector<uint8_t> bytes;
  status = ReadFile(path, bytes);
  if (status != DecodeStatus::ok) {
    return status;
  }
  if (format == Format::jpeg) {
    return DecodeJpeg(bytes, max_bytes, out);
  }
  if (format == Format::webp) {
    return DecodeWebp(bytes, max_bytes, out);
  }
  return DecodeAvif(bytes, max_bytes, out);
}

}  // namespace tsumiru
