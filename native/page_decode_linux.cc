// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include <avif/avif.h>
#include <png.h>
#include <turbojpeg.h>
#include <webp/decode.h>

#include <cstdio>
#include <cstring>
#include <memory>
#include <vector>

#include "page_decode.h"

namespace tsumiru {

namespace {

enum class Format { jpeg, png, webp, avif, other };

constexpr size_t kHeaderBytes = 32;

DecodeStatus SniffFormat(const std::string& path, Format& format) {
  FILE* file = std::fopen(path.c_str(), "rb");
  if (file == nullptr) {
    return DecodeStatus::io_error;
  }
  uint8_t head[kHeaderBytes] = {};
  const size_t count = std::fread(head, 1, sizeof(head), file);
  const bool failed = std::ferror(file) != 0;
  std::fclose(file);
  if (failed) {
    return DecodeStatus::io_error;
  }
  format = Format::other;
  static const uint8_t kPngSignature[8] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
  if (count >= 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF) {
    format = Format::jpeg;
  } else if (count >= sizeof(kPngSignature) && std::memcmp(head, kPngSignature, sizeof(kPngSignature)) == 0) {
    format = Format::png;
  } else if (count >= 12 && std::memcmp(head, "RIFF", 4) == 0 && std::memcmp(head + 8, "WEBP", 4) == 0) {
    format = Format::webp;
  } else if (count >= 12 && std::memcmp(head + 4, "ftyp", 4) == 0) {
    for (size_t offset = 8; offset + 4 <= count; offset += 4) {
      if (offset == 12) {
        continue;
      }
      if (std::memcmp(head + offset, "avif", 4) == 0 || std::memcmp(head + offset, "avis", 4) == 0) {
        format = Format::avif;
        break;
      }
    }
  }
  return DecodeStatus::ok;
}

DecodeStatus ReadFile(const std::string& path, std::vector<uint8_t>& bytes) {
  FILE* file = std::fopen(path.c_str(), "rb");
  if (file == nullptr) {
    return DecodeStatus::io_error;
  }
  bool ok = std::fseek(file, 0, SEEK_END) == 0;
  const long size = ok ? std::ftell(file) : -1;
  ok = ok && size > 0 && std::fseek(file, 0, SEEK_SET) == 0;
  if (ok) {
    bytes.resize(static_cast<size_t>(size));
    ok = std::fread(bytes.data(), 1, bytes.size(), file) == bytes.size();
  }
  std::fclose(file);
  return ok ? DecodeStatus::ok : DecodeStatus::io_error;
}

bool ReadTiffU16(const uint8_t* data, size_t size, size_t offset, bool little, uint32_t& value) {
  if (offset > size || size - offset < 2) {
    return false;
  }
  const uint8_t* p = data + offset;
  value = little ? (p[0] | (p[1] << 8)) : ((p[0] << 8) | p[1]);
  return true;
}

bool ReadTiffU32(const uint8_t* data, size_t size, size_t offset, bool little, uint32_t& value) {
  if (offset > size || size - offset < 4) {
    return false;
  }
  const uint8_t* p = data + offset;
  value = little ? (static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
                    (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24))
                 : (static_cast<uint32_t>(p[3]) | (static_cast<uint32_t>(p[2]) << 8) |
                    (static_cast<uint32_t>(p[1]) << 16) | (static_cast<uint32_t>(p[0]) << 24));
  return true;
}

// Returns false only when IFD0 carries an Orientation other than 1. Malformed data counts as upright.
bool TiffOrientationIsUpright(const uint8_t* tiff, size_t size) {
  if (size < 8) {
    return true;
  }
  bool little = false;
  if (tiff[0] == 'I' && tiff[1] == 'I') {
    little = true;
  } else if (!(tiff[0] == 'M' && tiff[1] == 'M')) {
    return true;
  }
  uint32_t magic = 0;
  uint32_t ifd = 0;
  uint32_t count = 0;
  if (!ReadTiffU16(tiff, size, 2, little, magic) || magic != 42 ||
      !ReadTiffU32(tiff, size, 4, little, ifd) || !ReadTiffU16(tiff, size, ifd, little, count)) {
    return true;
  }
  for (uint32_t i = 0; i < count; ++i) {
    const size_t entry = static_cast<size_t>(ifd) + 2 + static_cast<size_t>(i) * 12;
    uint32_t tag = 0;
    uint32_t type = 0;
    uint32_t value = 0;
    if (!ReadTiffU16(tiff, size, entry, little, tag) || !ReadTiffU16(tiff, size, entry + 2, little, type) ||
        !ReadTiffU16(tiff, size, entry + 8, little, value)) {
      return true;
    }
    if (tag == 0x0112) {
      return type != 3 || value == 1;
    }
  }
  return true;
}

// Scans JPEG marker segments up to SOS for an APP1 Exif block and checks its Orientation.
bool JpegOrientationIsUpright(const std::vector<uint8_t>& bytes) {
  const uint8_t* data = bytes.data();
  const size_t size = bytes.size();
  size_t pos = 2;
  while (pos + 4 <= size) {
    if (data[pos] != 0xFF) {
      return true;
    }
    const uint8_t marker = data[pos + 1];
    if (marker == 0xFF) {
      pos += 1;
      continue;
    }
    if (marker == 0xDA || marker == 0xD9) {
      return true;
    }
    if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      pos += 2;
      continue;
    }
    const size_t length = (static_cast<size_t>(data[pos + 2]) << 8) | data[pos + 3];
    if (length < 2 || length > size - pos - 2) {
      return true;
    }
    if (marker == 0xE1 && length >= 8 && std::memcmp(data + pos + 4, "Exif\0\0", 6) == 0) {
      return TiffOrientationIsUpright(data + pos + 10, length - 8);
    }
    pos += 2 + length;
  }
  return true;
}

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

DecodeStatus WebpInfo(const std::vector<uint8_t>& bytes, int32_t& width, int32_t& height, bool& animated) {
  WebPBitstreamFeatures features;
  if (WebPGetFeatures(bytes.data(), bytes.size(), &features) != VP8_STATUS_OK || features.width <= 0 ||
      features.height <= 0) {
    return DecodeStatus::decode_failed;
  }
  width = features.width;
  height = features.height;
  animated = features.has_animation != 0;
  return DecodeStatus::ok;
}

DecodeStatus DecodeWebp(const std::vector<uint8_t>& bytes, int64_t max_bytes, DecodedPage& out) {
  int32_t width = 0;
  int32_t height = 0;
  bool animated = false;
  const DecodeStatus info = WebpInfo(bytes, width, height, animated);
  if (info != DecodeStatus::ok) {
    return info;
  }
  if (animated) {
    return DecodeStatus::unsupported;
  }
  if (static_cast<int64_t>(width) * height * 4 > max_bytes) {
    return DecodeStatus::too_large;
  }
  out.width = width;
  out.height = height;
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  WebPDecoderConfig config;
  if (!WebPInitDecoderConfig(&config)) {
    return DecodeStatus::decode_failed;
  }
  config.output.colorspace = MODE_rgbA;
  config.output.width = width;
  config.output.height = height;
  config.output.is_external_memory = 1;
  config.output.u.RGBA.rgba = out.rgba.data();
  config.output.u.RGBA.stride = width * 4;
  config.output.u.RGBA.size = out.rgba.size();
  if (WebPDecode(bytes.data(), bytes.size(), &config) != VP8_STATUS_OK) {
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

// Walks the chunk list up to the first IDAT, where an APNG declares its acTL chunk.
bool PngIsAnimated(const std::string& path) {
  FILE* file = std::fopen(path.c_str(), "rb");
  if (file == nullptr) {
    return false;
  }
  bool animated = false;
  uint8_t signature[8];
  uint64_t offset = sizeof(signature);
  if (std::fread(signature, 1, sizeof(signature), file) == sizeof(signature)) {
    for (;;) {
      uint8_t chunk[8];
      if (std::fread(chunk, 1, sizeof(chunk), file) != sizeof(chunk)) {
        break;
      }
      const uint64_t length = (static_cast<uint64_t>(chunk[0]) << 24) | (static_cast<uint64_t>(chunk[1]) << 16) |
                              (static_cast<uint64_t>(chunk[2]) << 8) | static_cast<uint64_t>(chunk[3]);
      if (std::memcmp(chunk + 4, "acTL", 4) == 0) {
        animated = true;
        break;
      }
      if (std::memcmp(chunk + 4, "IDAT", 4) == 0 || std::memcmp(chunk + 4, "IEND", 4) == 0) {
        break;
      }
      offset += 12 + length;
      if (std::fseek(file, static_cast<long>(offset), SEEK_SET) != 0) {
        break;
      }
    }
  }
  std::fclose(file);
  return animated;
}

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
