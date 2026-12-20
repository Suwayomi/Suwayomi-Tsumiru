// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include <windows.h>

#include <sys/stat.h>

#include <wincodec.h>

#include <wrl/client.h>

#include <cstdint>
#include <string>
#include <vector>

#include "page_decode.h"
#include "page_sniff.h"

namespace tsumiru {

namespace {

using Microsoft::WRL::ComPtr;

class ComScope {
 public:
  ComScope() : result_(::CoInitializeEx(nullptr, COINIT_MULTITHREADED)) {}
  ~ComScope() {
    if (result_ == S_OK || result_ == S_FALSE) {
      ::CoUninitialize();
    }
  }
  ComScope(const ComScope&) = delete;
  ComScope& operator=(const ComScope&) = delete;
  bool usable() const { return result_ == S_OK || result_ == S_FALSE || result_ == RPC_E_CHANGED_MODE; }

 private:
  HRESULT result_;
};

bool HaveFile(const std::string& path) {
  struct _stat64 st;
  return ::_wstat64(Utf8ToWide(path).c_str(), &st) == 0;
}

DecodeStatus OpenDecoder(IWICImagingFactory* factory, Format format, const std::string& path,
                         ComPtr<IWICBitmapDecoder>& decoder) {
  const std::wstring wide = Utf8ToWide(path);
  const HRESULT hr = factory->CreateDecoderFromFilename(wide.c_str(), nullptr, GENERIC_READ,
                                                        WICDecodeMetadataCacheOnDemand, &decoder);
  if (SUCCEEDED(hr)) {
    return DecodeStatus::ok;
  }
  if (format == Format::avif && hr == WINCODEC_ERR_COMPONENTNOTFOUND) {
    return DecodeStatus::unsupported;
  }
  return DecodeStatus::decode_failed;
}

DecodeStatus OpenFactory(ComScope& com, ComPtr<IWICImagingFactory>& factory) {
  if (!com.usable()) {
    return DecodeStatus::decode_failed;
  }
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      !factory) {
    return DecodeStatus::decode_failed;
  }
  return DecodeStatus::ok;
}

DecodeStatus FrameSize(IWICBitmapFrameDecode* frame, int32_t& width, int32_t& height) {
  UINT w = 0;
  UINT h = 0;
  if (FAILED(frame->GetSize(&w, &h)) || w == 0u || h == 0u || w > static_cast<UINT>(INT32_MAX) ||
      h > static_cast<UINT>(INT32_MAX)) {
    return DecodeStatus::decode_failed;
  }
  width = static_cast<int32_t>(w);
  height = static_cast<int32_t>(h);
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
  if (format == Format::other) {
    return DecodeStatus::unsupported;
  }
  if (format == Format::webp) {
    std::vector<uint8_t> bytes;
    status = ReadFile(path, bytes);
    if (status != DecodeStatus::ok) {
      return status;
    }
    return WebpInfo(bytes, width, height, animated);
  }
  if (format == Format::jpeg) {
    std::vector<uint8_t> bytes;
    status = ReadFile(path, bytes);
    if (status != DecodeStatus::ok) {
      return status;
    }
    if (!JpegOrientationIsUpright(bytes)) {
      return DecodeStatus::unsupported;
    }
  } else if (!HaveFile(path)) {
    return DecodeStatus::io_error;
  }
  ComScope com;
  ComPtr<IWICImagingFactory> factory;
  status = OpenFactory(com, factory);
  if (status != DecodeStatus::ok) {
    return status;
  }
  ComPtr<IWICBitmapDecoder> decoder;
  status = OpenDecoder(factory.Get(), format, path, decoder);
  if (status != DecodeStatus::ok) {
    return status;
  }
  UINT count = 0;
  if (FAILED(decoder->GetFrameCount(&count))) {
    return DecodeStatus::decode_failed;
  }
  if (format == Format::png) {
    animated = PngIsAnimated(path) || count > 1u;
  } else {
    animated = count > 1u;
  }
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame)) || !frame) {
    return DecodeStatus::decode_failed;
  }
  if (format == Format::jpeg) {
    GUID pixel = {};
    if (FAILED(frame->GetPixelFormat(&pixel))) {
      return DecodeStatus::decode_failed;
    }
    if (pixel == GUID_WICPixelFormat32bppCMYK) {
      return DecodeStatus::unsupported;
    }
  }
  return FrameSize(frame.Get(), width, height);
}

DecodeStatus decode_page(const std::string& path, int64_t max_bytes, DecodedPage& out) {
  Format format = Format::other;
  DecodeStatus status = SniffFormat(path, format);
  if (status != DecodeStatus::ok) {
    return status;
  }
  if (format == Format::other) {
    return DecodeStatus::unsupported;
  }
  if (format == Format::webp) {
    std::vector<uint8_t> bytes;
    status = ReadFile(path, bytes);
    if (status != DecodeStatus::ok) {
      return status;
    }
    return DecodeWebp(bytes, max_bytes, out);
  }
  if (format == Format::png && PngIsAnimated(path)) {
    return DecodeStatus::unsupported;
  }
  if (format == Format::jpeg) {
    std::vector<uint8_t> bytes;
    status = ReadFile(path, bytes);
    if (status != DecodeStatus::ok) {
      return status;
    }
    if (!JpegOrientationIsUpright(bytes)) {
      return DecodeStatus::unsupported;
    }
  } else if (!HaveFile(path)) {
    return DecodeStatus::io_error;
  }
  ComScope com;
  ComPtr<IWICImagingFactory> factory;
  status = OpenFactory(com, factory);
  if (status != DecodeStatus::ok) {
    return status;
  }
  ComPtr<IWICBitmapDecoder> decoder;
  status = OpenDecoder(factory.Get(), format, path, decoder);
  if (status != DecodeStatus::ok) {
    return status;
  }
  UINT count = 0;
  if (FAILED(decoder->GetFrameCount(&count))) {
    return DecodeStatus::decode_failed;
  }
  if (count != 1u) {
    return count == 0u ? DecodeStatus::decode_failed : DecodeStatus::unsupported;
  }
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame)) || !frame) {
    return DecodeStatus::decode_failed;
  }
  if (format == Format::jpeg) {
    GUID pixel = {};
    if (FAILED(frame->GetPixelFormat(&pixel))) {
      return DecodeStatus::decode_failed;
    }
    if (pixel == GUID_WICPixelFormat32bppCMYK) {
      return DecodeStatus::unsupported;
    }
  }
  int32_t width = 0;
  int32_t height = 0;
  status = FrameSize(frame.Get(), width, height);
  if (status != DecodeStatus::ok) {
    return status;
  }
  if (static_cast<int64_t>(width) * height * 4 > max_bytes) {
    return DecodeStatus::too_large;
  }
  ComPtr<IWICFormatConverter> converter;
  if (FAILED(factory->CreateFormatConverter(&converter)) || !converter) {
    return DecodeStatus::decode_failed;
  }
  if (FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppPRGBA, WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom))) {
    return DecodeStatus::decode_failed;
  }
  const int64_t row = static_cast<int64_t>(width) * 4;
  if (row > static_cast<int64_t>(UINT32_MAX)) {
    return DecodeStatus::too_large;
  }
  out.width = width;
  out.height = height;
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  if (FAILED(converter->CopyPixels(nullptr, static_cast<UINT>(row), static_cast<UINT>(out.rgba.size()),
                                   out.rgba.data()))) {
    return DecodeStatus::decode_failed;
  }
  return DecodeStatus::ok;
}

}  // namespace tsumiru
