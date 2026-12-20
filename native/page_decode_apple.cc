// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdint>
#include <new>
#include <string>

#include "page_decode.h"

namespace tsumiru {

namespace {

template <typename T>
class CfHandle {
 public:
  CfHandle() = default;
  ~CfHandle() { reset(); }
  CfHandle(const CfHandle&) = delete;
  CfHandle& operator=(const CfHandle&) = delete;

  void reset(T ref = nullptr) {
    if (ref_ != nullptr) {
      CFRelease(ref_);
    }
    ref_ = ref;
  }
  T get() const { return ref_; }

 private:
  T ref_ = nullptr;
};

struct PageInfo {
  int64_t width = 0;
  int64_t height = 0;
  size_t count = 0;
};

bool ReadNumber(CFDictionaryRef props, CFStringRef key, int64_t& value) {
  const CFTypeRef number = CFDictionaryGetValue(props, key);
  return number != nullptr && CFGetTypeID(number) == CFNumberGetTypeID() &&
         CFNumberGetValue(static_cast<CFNumberRef>(number), kCFNumberSInt64Type, &value);
}

DecodeStatus OpenSource(const std::string& path, CfHandle<CGImageSourceRef>& source) {
  struct stat st;
  if (stat(path.c_str(), &st) != 0 || access(path.c_str(), R_OK) != 0) {
    return DecodeStatus::io_error;
  }
  CfHandle<CFURLRef> url;
  url.reset(CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault,
                                                    reinterpret_cast<const UInt8*>(path.c_str()),
                                                    static_cast<CFIndex>(path.size()), false));
  if (url.get() == nullptr) {
    return DecodeStatus::decode_failed;
  }
  source.reset(CGImageSourceCreateWithURL(url.get(), nullptr));
  if (source.get() == nullptr || CGImageSourceGetType(source.get()) == nullptr) {
    return DecodeStatus::unsupported;
  }
  return DecodeStatus::ok;
}

DecodeStatus ReadInfo(CGImageSourceRef source, PageInfo& info) {
  CfHandle<CFDictionaryRef> props;
  props.reset(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
  if (props.get() == nullptr) {
    return DecodeStatus::decode_failed;
  }
  int64_t width = 0;
  int64_t height = 0;
  if (!ReadNumber(props.get(), kCGImagePropertyPixelWidth, width) ||
      !ReadNumber(props.get(), kCGImagePropertyPixelHeight, height) || width <= 0 || height <= 0 ||
      width > INT32_MAX || height > INT32_MAX) {
    return DecodeStatus::decode_failed;
  }
  if (CFDictionaryContainsKey(props.get(), kCGImagePropertyOrientation)) {
    int64_t orientation = 0;
    if (!ReadNumber(props.get(), kCGImagePropertyOrientation, orientation) || orientation != 1) {
      return DecodeStatus::unsupported;
    }
  }
  info.width = width;
  info.height = height;
  info.count = CGImageSourceGetCount(source);
  return DecodeStatus::ok;
}

}  // namespace

DecodeStatus probe_page(const std::string& path, int32_t& width, int32_t& height, bool& animated) {
  animated = false;
  CfHandle<CGImageSourceRef> source;
  DecodeStatus status = OpenSource(path, source);
  if (status != DecodeStatus::ok) {
    return status;
  }
  PageInfo info;
  status = ReadInfo(source.get(), info);
  if (status != DecodeStatus::ok) {
    return status;
  }
  width = static_cast<int32_t>(info.width);
  height = static_cast<int32_t>(info.height);
  animated = info.count > 1;
  return DecodeStatus::ok;
}

DecodeStatus decode_page(const std::string& path, int64_t max_bytes, DecodedPage& out) {
  try {
    CfHandle<CGImageSourceRef> source;
    DecodeStatus status = OpenSource(path, source);
    if (status != DecodeStatus::ok) {
      return status;
    }
    PageInfo info;
    status = ReadInfo(source.get(), info);
    if (status != DecodeStatus::ok) {
      return status;
    }
    if (info.count > 1) {
      return DecodeStatus::unsupported;
    }
    const int64_t pixels = info.width * info.height;
    if (pixels > max_bytes / 4) {
      return DecodeStatus::too_large;
    }
    const size_t row_bytes = static_cast<size_t>(info.width) * 4;
    out.rgba.assign(static_cast<size_t>(pixels) * 4, 0);

    CfHandle<CGImageRef> image;
    image.reset(CGImageSourceCreateImageAtIndex(source.get(), 0, nullptr));
    CfHandle<CGColorSpaceRef> space;
    space.reset(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
    if (image.get() == nullptr || space.get() == nullptr) {
      return DecodeStatus::decode_failed;
    }
    CfHandle<CGContextRef> context;
    context.reset(CGBitmapContextCreate(out.rgba.data(), static_cast<size_t>(info.width),
                                        static_cast<size_t>(info.height), 8, row_bytes, space.get(),
                                        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big));
    if (context.get() == nullptr) {
      return DecodeStatus::decode_failed;
    }
    CGContextDrawImage(context.get(),
                       CGRectMake(0, 0, static_cast<CGFloat>(info.width), static_cast<CGFloat>(info.height)),
                       image.get());
    out.width = static_cast<int32_t>(info.width);
    out.height = static_cast<int32_t>(info.height);
    return DecodeStatus::ok;
  } catch (const std::bad_alloc&) {
    return DecodeStatus::decode_failed;
  }
}

}  // namespace tsumiru
