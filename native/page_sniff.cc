// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include "page_sniff.h"

#include <cstdio>
#include <cstring>

#ifdef _WIN32
#include <windows.h>
#endif

namespace tsumiru {

namespace {

#ifdef _WIN32
FILE* OpenRead(const std::string& path) {
  const std::wstring wide = Utf8ToWide(path);
  return ::_wfopen(wide.c_str(), L"rb");
}
#else
FILE* OpenRead(const std::string& path) { return std::fopen(path.c_str(), "rb"); }
#endif

constexpr size_t kHeaderBytes = 32;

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

}  // namespace

DecodeStatus SniffFormat(const std::string& path, Format& format) {
  FILE* file = OpenRead(path);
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
  FILE* file = OpenRead(path);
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

bool PngIsAnimated(const std::string& path) {
  FILE* file = OpenRead(path);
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

#ifdef _WIN32
std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int size = static_cast<int>(utf8.size());
  const int needed = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), size, nullptr, 0);
  if (needed <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  if (::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), size, wide.data(), needed) != needed) {
    return std::wstring();
  }
  return wide;
}
#endif

}  // namespace tsumiru
