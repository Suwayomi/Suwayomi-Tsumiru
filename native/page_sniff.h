// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "page_decode.h"

namespace tsumiru {

enum class Format { jpeg, png, webp, avif, other };

DecodeStatus SniffFormat(const std::string& path, Format& format);
DecodeStatus ReadFile(const std::string& path, std::vector<uint8_t>& bytes);

bool TiffOrientationIsUpright(const uint8_t* tiff, size_t size);
bool JpegOrientationIsUpright(const std::vector<uint8_t>& bytes);
bool PngIsAnimated(const std::string& path);

// Shared libwebp entry points, defined in page_webp.cc.
DecodeStatus WebpInfo(const std::vector<uint8_t>& bytes, int32_t& width, int32_t& height, bool& animated);
DecodeStatus DecodeWebp(const std::vector<uint8_t>& bytes, int64_t max_bytes, DecodedPage& out);

#ifdef _WIN32
std::wstring Utf8ToWide(const std::string& utf8);
#endif

}  // namespace tsumiru
