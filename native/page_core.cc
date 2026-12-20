// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

#include "tsumiru_pages.h"

#include <sys/stat.h>

#include <cstdint>
#include <cstdio>
#include <list>
#include <mutex>
#include <string>
#include <utility>

#include "page_decode.h"

#ifdef _WIN32
#include "page_sniff.h"
#endif

#ifdef __APPLE__
#include <TargetConditionals.h>
#endif

namespace {

#if defined(__APPLE__) && TARGET_OS_IPHONE
constexpr int64_t kMaxPageBytes = 128LL * 1024 * 1024;
#else
constexpr int64_t kMaxPageBytes = 256LL * 1024 * 1024;
#endif
constexpr size_t kCacheEntries = 2;

struct CacheEntry {
  std::string path;
  int64_t size = 0;
  int64_t mtime = 0;
  tsumiru::DecodedPage page;
};

std::mutex g_mutex;
std::list<CacheEntry> g_cache;

int32_t ProbeStatus(tsumiru::DecodeStatus status) {
  switch (status) {
    case tsumiru::DecodeStatus::ok:
      return TSUMIRU_PAGES_OK;
    case tsumiru::DecodeStatus::io_error:
      return TSUMIRU_PAGES_IO_ERROR;
    case tsumiru::DecodeStatus::unsupported:
      return TSUMIRU_PAGES_UNSUPPORTED;
    default:
      return TSUMIRU_PAGES_DECODE_FAILED;
  }
}

int32_t WriteStatus(tsumiru::DecodeStatus status) {
  switch (status) {
    case tsumiru::DecodeStatus::ok:
      return TSUMIRU_PAGES_OK;
    case tsumiru::DecodeStatus::io_error:
      return TSUMIRU_PAGES_IO_ERROR;
    case tsumiru::DecodeStatus::too_large:
      return TSUMIRU_PAGES_TOO_LARGE;
    case tsumiru::DecodeStatus::unsupported:
      return TSUMIRU_PAGES_UNSUPPORTED;
    default:
      return TSUMIRU_PAGES_DECODE_FAILED;
  }
}

tsumiru::DecodeStatus LoadPage(const char* path, const tsumiru::DecodedPage*& page) {
#ifdef _WIN32
  struct _stat64 st;
  if (::_wstat64(tsumiru::Utf8ToWide(path).c_str(), &st) != 0) {
    return tsumiru::DecodeStatus::io_error;
  }
#else
  struct stat st;
  if (stat(path, &st) != 0) {
    return tsumiru::DecodeStatus::io_error;
  }
#endif
  for (auto it = g_cache.begin(); it != g_cache.end(); ++it) {
    if (it->path != path) {
      continue;
    }
    if (it->size == st.st_size && it->mtime == st.st_mtime) {
      g_cache.splice(g_cache.begin(), g_cache, it);
      page = &g_cache.front().page;
      return tsumiru::DecodeStatus::ok;
    }
    g_cache.erase(it);
    break;
  }
  while (g_cache.size() >= kCacheEntries) {
    g_cache.pop_back();
  }
  CacheEntry entry;
  entry.path = path;
  entry.size = st.st_size;
  entry.mtime = st.st_mtime;
  const tsumiru::DecodeStatus status = tsumiru::decode_page(path, kMaxPageBytes, entry.page);
  if (status != tsumiru::DecodeStatus::ok) {
    return status;
  }
  g_cache.push_front(std::move(entry));
  page = &g_cache.front().page;
  return tsumiru::DecodeStatus::ok;
}

int32_t WriteRows(const tsumiru::DecodedPage& page, int32_t top, int32_t height, const char* out_path) {
  const size_t row_bytes = static_cast<size_t>(page.width) * 4;
  const size_t offset = static_cast<size_t>(top) * row_bytes;
  const size_t total = static_cast<size_t>(height) * row_bytes;
#ifdef _WIN32
  FILE* out = ::_wfopen(tsumiru::Utf8ToWide(out_path).c_str(), L"wb");
#else
  FILE* out = std::fopen(out_path, "wb");
#endif
  if (out == nullptr) {
    return TSUMIRU_PAGES_IO_ERROR;
  }
  const bool written = std::fwrite(page.rgba.data() + offset, 1, total, out) == total;
  const bool closed = std::fclose(out) == 0;
  if (written && closed) {
    return TSUMIRU_PAGES_OK;
  }
#ifdef _WIN32
  ::_wremove(tsumiru::Utf8ToWide(out_path).c_str());
#else
  std::remove(out_path);
#endif
  return TSUMIRU_PAGES_IO_ERROR;
}

}  // namespace

extern "C" TSUMIRU_PAGES_EXPORT int32_t tsumiru_pages_probe(const char* path, int32_t* width, int32_t* height, int32_t* animated) {
  if (path == nullptr || width == nullptr || height == nullptr || animated == nullptr) {
    return TSUMIRU_PAGES_DECODE_FAILED;
  }
  try {
    int32_t page_width = 0;
    int32_t page_height = 0;
    bool page_animated = false;
    const tsumiru::DecodeStatus status = tsumiru::probe_page(path, page_width, page_height, page_animated);
    if (status != tsumiru::DecodeStatus::ok) {
      return ProbeStatus(status);
    }
    *width = page_width;
    *height = page_height;
    *animated = page_animated ? 1 : 0;
    return TSUMIRU_PAGES_OK;
  } catch (...) {
    return TSUMIRU_PAGES_DECODE_FAILED;
  }
}

extern "C" TSUMIRU_PAGES_EXPORT int32_t tsumiru_pages_write_strip(const char* path, int32_t top, int32_t height, const char* out_path, int32_t* out_width, int32_t* out_height, int32_t* out_row_bytes) {
  if (path == nullptr || out_path == nullptr || out_width == nullptr || out_height == nullptr || out_row_bytes == nullptr) {
    return TSUMIRU_PAGES_DECODE_FAILED;
  }
  try {
    std::lock_guard<std::mutex> lock(g_mutex);
    const tsumiru::DecodedPage* page = nullptr;
    const tsumiru::DecodeStatus status = LoadPage(path, page);
    if (status != tsumiru::DecodeStatus::ok) {
      return WriteStatus(status);
    }
    if (top < 0 || height <= 0 || static_cast<int64_t>(top) + height > page->height) {
      return TSUMIRU_PAGES_DECODE_FAILED;
    }
    const int32_t result = WriteRows(*page, top, height, out_path);
    if (result != TSUMIRU_PAGES_OK) {
      return result;
    }
    *out_width = page->width;
    *out_height = height;
    *out_row_bytes = page->width * 4;
    return TSUMIRU_PAGES_OK;
  } catch (...) {
    return TSUMIRU_PAGES_DECODE_FAILED;
  }
}

extern "C" TSUMIRU_PAGES_EXPORT void tsumiru_pages_clear(void) {
  try {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_cache.clear();
  } catch (...) {
  }
}
