// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#ifndef TSUMIRU_PAGES_H_
#define TSUMIRU_PAGES_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TSUMIRU_PAGES_OK 0
#define TSUMIRU_PAGES_IO_ERROR -1
#define TSUMIRU_PAGES_DECODE_FAILED -2
#define TSUMIRU_PAGES_TOO_LARGE -3
#define TSUMIRU_PAGES_UNSUPPORTED -4

#if defined(_WIN32)
#define TSUMIRU_PAGES_EXPORT __declspec(dllexport)
#else
#define TSUMIRU_PAGES_EXPORT __attribute__((visibility("default")))
#endif

TSUMIRU_PAGES_EXPORT int32_t tsumiru_pages_probe(const char* path, int32_t* width, int32_t* height, int32_t* animated);
TSUMIRU_PAGES_EXPORT int32_t tsumiru_pages_write_strip(const char* path, int32_t top, int32_t height, const char* out_path, int32_t* out_width, int32_t* out_height, int32_t* out_row_bytes);
TSUMIRU_PAGES_EXPORT void tsumiru_pages_clear(void);

#ifdef __cplusplus
}
#endif

#endif  // TSUMIRU_PAGES_H_
