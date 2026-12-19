// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace tsumiru {

enum class DecodeStatus { ok, io_error, decode_failed, too_large, unsupported };

struct DecodedPage {
  int32_t width = 0;
  int32_t height = 0;
  std::vector<uint8_t> rgba;  // premultiplied RGBA8888, rows tightly packed
};

DecodeStatus probe_page(const std::string& path, int32_t& width, int32_t& height, bool& animated);

// Must check width*height*4 against max_bytes from the header BEFORE allocating and return too_large if over.
DecodeStatus decode_page(const std::string& path, int64_t max_bytes, DecodedPage& out);

}  // namespace tsumiru
