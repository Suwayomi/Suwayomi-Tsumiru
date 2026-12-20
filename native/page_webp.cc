// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include "page_sniff.h"

#include <webp/decode.h>

#include <cstdint>
#include <vector>

namespace tsumiru {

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

}  // namespace tsumiru
