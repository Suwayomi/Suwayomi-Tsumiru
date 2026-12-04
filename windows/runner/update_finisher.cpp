#include "update_finisher.h"

#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <wchar.h>
#include <windows.h>
#include <bcrypt.h>
#include <shellapi.h>

#include <algorithm>
#include <string>
#include <unordered_set>
#include <utility>
#include <vector>

namespace {

constexpr int kExitTimeout = 2;
constexpr int kExitFailed = 3;
constexpr wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kRecoveryErrorMessage[] =
    L"Tsumiru could not finish updating. Delete the .tsumiru-update folder "
    L"next to tsumiru.exe, then unzip the latest Windows zip from GitHub "
    L"over this folder.";

struct UpdatePaths {
  std::wstring update_dir;
  std::wstring stage_dir;
  std::wstring incoming_dir;
  std::wstring marker;
  std::wstring log;
  std::wstring pending_old;

  explicit UpdatePaths(const std::wstring& install_dir)
      : update_dir(install_dir + L"\\.tsumiru-update"),
        stage_dir(update_dir + L"\\new"),
        incoming_dir(update_dir + L"\\incoming"),
        marker(update_dir + L"\\swapping"),
        log(update_dir + L"\\finish.log"),
        pending_old(update_dir + L"\\pending-old.txt") {}
};

struct ManifestEntry {
  std::string sha256_hex;
  uint64_t size = 0;
  std::wstring relative;
};

struct JournalEntry {
  std::wstring relative;
  bool had_old;
};

HANDLE g_log = INVALID_HANDLE_VALUE;
HANDLE g_instance_mutex = nullptr;

struct LogGuard {
  explicit LogGuard(const std::wstring& path) {
    g_log = ::CreateFileW(path.c_str(), FILE_APPEND_DATA,
                          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                          OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  }
  ~LogGuard() {
    if (g_log != INVALID_HANDLE_VALUE) {
      ::CloseHandle(g_log);
      g_log = INVALID_HANDLE_VALUE;
    }
  }
};

struct MutexGuard {
  HANDLE handle = nullptr;
  bool owned = false;
  DWORD wait_result = WAIT_FAILED;

  MutexGuard(const std::wstring& name, DWORD wait_ms) {
    handle = ::CreateMutexW(nullptr, FALSE, name.c_str());
    if (handle == nullptr) return;
    wait_result = ::WaitForSingleObject(handle, wait_ms);
    owned = (wait_result == WAIT_OBJECT_0 || wait_result == WAIT_ABANDONED);
  }

  void Release() {
    if (handle != nullptr) {
      if (owned) ::ReleaseMutex(handle);
      ::CloseHandle(handle);
      handle = nullptr;
      owned = false;
    }
  }

  ~MutexGuard() { Release(); }
};

void ReleaseInstanceMutex() {
  if (g_instance_mutex != nullptr) {
    ::ReleaseMutex(g_instance_mutex);
    ::CloseHandle(g_instance_mutex);
    g_instance_mutex = nullptr;
  }
}

std::string Narrow(const std::wstring& wide) {
  if (wide.empty()) return {};
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr, 0,
                                   nullptr, nullptr);
  if (size <= 1) return {};
  std::string out(static_cast<size_t>(size - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, out.data(), size, nullptr,
                        nullptr);
  return out;
}

std::wstring Widen(const std::string& utf8) {
  if (utf8.empty() || utf8.find('\0') != std::string::npos) return {};
  int size = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                                   static_cast<int>(utf8.size()), nullptr, 0);
  if (size <= 0) return {};
  std::wstring out(static_cast<size_t>(size), L'\0');
  if (::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                            static_cast<int>(utf8.size()), out.data(),
                            size) <= 0) {
    return {};
  }
  return out;
}

std::wstring ToLowerWide(std::wstring text) {
  if (!text.empty()) {
    ::CharLowerBuffW(text.data(), static_cast<DWORD>(text.size()));
  }
  return text;
}

std::string BytesToLowerHex(const UCHAR* data, size_t len) {
  static constexpr char kHex[] = "0123456789abcdef";
  std::string out(len * 2, '\0');
  for (size_t i = 0; i < len; ++i) {
    out[i * 2] = kHex[(data[i] >> 4) & 0xF];
    out[i * 2 + 1] = kHex[data[i] & 0xF];
  }
  return out;
}

void Log(const std::string& line) {
  if (g_log == INVALID_HANDLE_VALUE) return;
  std::string text = line + "\n";
  DWORD written = 0;
  ::WriteFile(g_log, text.c_str(), static_cast<DWORD>(text.size()), &written,
              nullptr);
}

void LogWide(const std::wstring& line) { Log(Narrow(line)); }

void LogFailure(const std::wstring& what) {
  DWORD err = ::GetLastError();
  LogWide(what + L" error=" + std::to_wstring(err));
}

std::wstring StripTrailingSlash(std::wstring path) {
  while (path.size() > 1 &&
         (path.back() == L'\\' || path.back() == L'/')) {
    path.pop_back();
  }
  return path;
}

std::wstring NormalizeInstallDir(const std::wstring& path) {
  std::wstring input = path;
  if (input.size() == 2 && input[1] == L':') input.push_back(L'\\');
  DWORD needed = ::GetFullPathNameW(input.c_str(), 0, nullptr, nullptr);
  std::wstring out = input;
  if (needed > 0) {
    std::wstring buf(needed, L'\0');
    DWORD len = ::GetFullPathNameW(input.c_str(), needed, buf.data(), nullptr);
    if (len > 0 && len < needed) {
      buf.resize(len);
      out = std::move(buf);
    }
  }
  for (wchar_t& ch : out) {
    if (ch == L'/') ch = L'\\';
  }
  return StripTrailingSlash(std::move(out));
}

std::wstring InstanceMutexName(const std::wstring& install_dir) {
  std::wstring lower = ToLowerWide(NormalizeInstallDir(install_dir));
  uint64_t hash = 14695981039346656037ULL;
  for (wchar_t ch : lower) {
    uint16_t code = static_cast<uint16_t>(ch);
    hash ^= static_cast<uint8_t>(code & 0xFF);
    hash *= 1099511628211ULL;
    hash ^= static_cast<uint8_t>((code >> 8) & 0xFF);
    hash *= 1099511628211ULL;
  }
  static constexpr wchar_t kHex[] = L"0123456789abcdef";
  std::wstring hex(16, L'0');
  for (int i = 15; i >= 0; --i) {
    hex[static_cast<size_t>(i)] = kHex[hash & 0xF];
    hash >>= 4;
  }
  return L"Local\\TsumiruInstance-" + hex;
}

bool EnsureDirectory(const std::wstring& path) {
  if (::CreateDirectoryW(path.c_str(), nullptr)) return true;
  DWORD error = ::GetLastError();
  if (error == ERROR_ALREADY_EXISTS) return true;
  size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring::npos) return false;
  if (!EnsureDirectory(path.substr(0, pos))) return false;
  if (::CreateDirectoryW(path.c_str(), nullptr)) return true;
  return ::GetLastError() == ERROR_ALREADY_EXISTS;
}

bool PathExists(const std::wstring& path) {
  return ::GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

bool IsMissing(DWORD err) {
  return err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND;
}

bool DeleteMarker(const std::wstring& path) {
  return ::DeleteFileW(path.c_str()) || IsMissing(::GetLastError());
}

bool EnsureParentDirectory(const std::wstring& target) {
  size_t pos = target.find_last_of(L"\\/");
  return pos == std::wstring::npos || EnsureDirectory(target.substr(0, pos));
}

bool MoveWriteThrough(const std::wstring& from, const std::wstring& to) {
  ::SetFileAttributesW(from.c_str(), FILE_ATTRIBUTE_NORMAL);
  ::SetFileAttributesW(to.c_str(), FILE_ATTRIBUTE_NORMAL);
  return ::MoveFileExW(from.c_str(), to.c_str(),
                       MOVEFILE_REPLACE_EXISTING |
                           MOVEFILE_WRITE_THROUGH) != 0;
}

bool FlushCloseOrDelete(HANDLE handle, const std::wstring& path) {
  BOOL flushed = ::FlushFileBuffers(handle);
  DWORD err = flushed ? 0 : ::GetLastError();
  ::CloseHandle(handle);
  if (!flushed) {
    ::DeleteFileW(path.c_str());
    ::SetLastError(err);
    return false;
  }
  return true;
}

bool CopyAndFlush(const std::wstring& source, const std::wstring& target) {
  if (!EnsureParentDirectory(target)) return false;
  ::SetFileAttributesW(target.c_str(), FILE_ATTRIBUTE_NORMAL);
  if (!::CopyFileW(source.c_str(), target.c_str(), FALSE)) return false;
  ::SetFileAttributesW(target.c_str(), FILE_ATTRIBUTE_NORMAL);
  HANDLE handle = ::CreateFileW(target.c_str(), GENERIC_WRITE, 0, nullptr,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    DWORD err = ::GetLastError();
    ::DeleteFileW(target.c_str());
    ::SetLastError(err);
    return false;
  }
  return FlushCloseOrDelete(handle, target);
}

void DeleteFileBestEffort(const std::wstring& path) {
  ::SetFileAttributesW(path.c_str(), FILE_ATTRIBUTE_NORMAL);
  ::DeleteFileW(path.c_str());
}

void DeleteFilesBestEffort(const std::vector<std::wstring>& paths) {
  for (const std::wstring& path : paths) {
    DeleteFileBestEffort(path);
  }
}

bool CreateMarkerFile(const std::wstring& path) {
  if (!EnsureParentDirectory(path)) return false;
  HANDLE handle = ::CreateFileW(path.c_str(), GENERIC_WRITE, FILE_SHARE_READ,
                                nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                                nullptr);
  if (handle == INVALID_HANDLE_VALUE) return false;
  return FlushCloseOrDelete(handle, path);
}

bool GetRunningExePath(std::wstring* out) {
  std::wstring buf(MAX_PATH, L'\0');
  while (true) {
    DWORD len = ::GetModuleFileNameW(nullptr, buf.data(),
                                     static_cast<DWORD>(buf.size()));
    if (len == 0) return false;
    if (len < buf.size()) {
      buf.resize(len);
      *out = std::move(buf);
      return true;
    }
    if (buf.size() >= 32768) return false;
    buf.resize(buf.size() * 2);
  }
}

bool InstallDirFromExePath(const std::wstring& exe_path, bool from_stage,
                           std::wstring* out) {
  size_t sep = exe_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos || sep == 0) return false;
  std::wstring dir = exe_path.substr(0, sep);
  if (!from_stage) {
    *out = std::move(dir);
    return true;
  }
  size_t new_sep = dir.find_last_of(L"\\/");
  if (new_sep == std::wstring::npos || new_sep == 0 ||
      ::_wcsicmp(dir.c_str() + new_sep + 1, L"new") != 0) {
    return false;
  }
  std::wstring update_dir = dir.substr(0, new_sep);
  size_t update_sep = update_dir.find_last_of(L"\\/");
  if (update_sep == std::wstring::npos || update_sep == 0 ||
      ::_wcsicmp(update_dir.c_str() + update_sep + 1, L".tsumiru-update") !=
          0) {
    return false;
  }
  *out = update_dir.substr(0, update_sep);
  return true;
}

bool QueryProcessImagePath(DWORD pid, std::wstring* out) {
  HANDLE proc = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (proc == nullptr) return false;
  std::wstring buf(MAX_PATH, L'\0');
  bool ok = false;
  while (true) {
    DWORD len = static_cast<DWORD>(buf.size());
    if (::QueryFullProcessImageNameW(proc, 0, buf.data(), &len)) {
      buf.resize(len);
      *out = std::move(buf);
      ok = true;
      break;
    }
    if (::GetLastError() != ERROR_INSUFFICIENT_BUFFER || buf.size() >= 32768) {
      break;
    }
    buf.resize(buf.size() * 2);
  }
  ::CloseHandle(proc);
  return ok;
}

struct FindWindowContext {
  const std::wstring* exe_path;
  DWORD self_pid;
  HWND found;
};

BOOL CALLBACK FindInstanceWindowProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<FindWindowContext*>(lparam);
  if (!::IsWindowVisible(hwnd)) return TRUE;
  wchar_t cls[64]{};
  int len = ::GetClassNameW(hwnd, cls, 64);
  if (len <= 0 || ::_wcsicmp(cls, kWindowClassName) != 0) return TRUE;
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  if (pid == 0 || pid == ctx->self_pid) return TRUE;
  std::wstring proc_path;
  if (!QueryProcessImagePath(pid, &proc_path)) return TRUE;
  if (::_wcsicmp(proc_path.c_str(), ctx->exe_path->c_str()) == 0) {
    ctx->found = hwnd;
    return FALSE;
  }
  return TRUE;
}

bool FocusExistingInstance(const std::wstring& exe_path) {
  FindWindowContext ctx{&exe_path, ::GetCurrentProcessId(), nullptr};
  ::EnumWindows(FindInstanceWindowProc, reinterpret_cast<LPARAM>(&ctx));
  if (ctx.found == nullptr) return false;
  if (::IsIconic(ctx.found)) {
    ::ShowWindow(ctx.found, SW_RESTORE);
  }
  ::SetForegroundWindow(ctx.found);
  return true;
}

bool IsSafeRelativePath(const std::wstring& rel) {
  if (rel.empty()) return false;
  if (rel.front() == L'\\' || rel.front() == L'/') return false;
  if (rel.back() == L'\\' || rel.back() == L'/') return false;
  if (rel.find(L':') != std::wstring::npos) return false;
  size_t start = 0;
  bool first = true;
  while (start < rel.size()) {
    size_t sep = rel.find_first_of(L"\\/", start);
    size_t len = (sep == std::wstring::npos) ? (rel.size() - start)
                                             : (sep - start);
    if (len == 0) return false;
    std::wstring seg = rel.substr(start, len);
    if (seg == L"." || seg == L"..") return false;
    if (first && ::_wcsicmp(seg.c_str(), L".tsumiru-update") == 0) return false;
    first = false;
    if (sep == std::wstring::npos) break;
    start = sep + 1;
  }
  return true;
}

bool EndsWithOld(const std::wstring& path) {
  constexpr size_t kSuffixLen = 4;
  if (path.size() <= kSuffixLen) return false;
  wchar_t prev = path[path.size() - kSuffixLen - 1];
  if (prev == L'\\' || prev == L'/') return false;
  return ::_wcsicmp(path.c_str() + path.size() - kSuffixLen, L".old") == 0;
}

bool ParsePositiveDword(const wchar_t* text, DWORD* out) {
  if (text == nullptr || text[0] < L'0' || text[0] > L'9') return false;
  errno = 0;
  wchar_t* end = nullptr;
  unsigned long value = ::wcstoul(text, &end, 10);
  if (errno == ERANGE || end == text || *end != L'\0' || value == 0) {
    return false;
  }
  *out = static_cast<DWORD>(value);
  return true;
}

bool ParseUint64(const std::string& text, uint64_t* out) {
  if (text.empty()) return false;
  uint64_t value = 0;
  for (char c : text) {
    if (c < '0' || c > '9') return false;
    uint64_t digit = static_cast<uint64_t>(c - '0');
    if (value > (UINT64_MAX - digit) / 10) return false;
    value = value * 10 + digit;
  }
  *out = value;
  return true;
}

bool ReadFileUtf8(const std::wstring& path, std::string* out) {
  HANDLE handle = ::CreateFileW(path.c_str(), GENERIC_READ,
                                FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) return false;
  std::string content;
  char buf[4096];
  bool ok = true;
  while (true) {
    DWORD read = 0;
    if (!::ReadFile(handle, buf, sizeof(buf), &read, nullptr)) {
      ok = false;
      break;
    }
    if (read == 0) break;
    content.append(buf, read);
  }
  ::CloseHandle(handle);
  if (!ok) return false;
  *out = std::move(content);
  return true;
}

bool WriteFileUtf8(const std::wstring& path, const std::string& content) {
  std::wstring tmp = path + L".tmp";
  HANDLE handle = ::CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr,
                                CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) return false;
  size_t offset = 0;
  bool ok = true;
  while (offset < content.size()) {
    DWORD written = 0;
    DWORD chunk = static_cast<DWORD>(content.size() - offset);
    if (!::WriteFile(handle, content.data() + offset, chunk, &written,
                     nullptr) ||
        written == 0) {
      ok = false;
      break;
    }
    offset += written;
  }
  if (ok && !::FlushFileBuffers(handle)) ok = false;
  ::CloseHandle(handle);
  if (!ok) {
    ::DeleteFileW(tmp.c_str());
    return false;
  }
  if (!::MoveFileExW(tmp.c_str(), path.c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    ::DeleteFileW(tmp.c_str());
    return false;
  }
  return true;
}

class Sha256Hasher {
 public:
  ~Sha256Hasher() {
    if (alg_ != nullptr) {
      ::BCryptCloseAlgorithmProvider(alg_, 0);
    }
  }

  bool Init() {
    if (!BCRYPT_SUCCESS(::BCryptOpenAlgorithmProvider(
            &alg_, BCRYPT_SHA256_ALGORITHM, nullptr, 0))) {
      return false;
    }
    DWORD cb = 0;
    DWORD hash_len = 0;
    if (!BCRYPT_SUCCESS(::BCryptGetProperty(
            alg_, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&object_len_),
            sizeof(object_len_), &cb, 0)) ||
        !BCRYPT_SUCCESS(::BCryptGetProperty(
            alg_, BCRYPT_HASH_LENGTH, reinterpret_cast<PUCHAR>(&hash_len),
            sizeof(hash_len), &cb, 0)) ||
        hash_len != 32 || object_len_ == 0) {
      return false;
    }
    return true;
  }

  bool FileMatches(const std::wstring& path, uint64_t expected_size,
                   const std::string& expected_hex) const {
    DWORD attrs = ::GetFileAttributesW(path.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES ||
        (attrs & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) {
      return false;
    }
    HANDLE file = ::CreateFileW(
        path.c_str(), GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER size{};
    if (!::GetFileSizeEx(file, &size) || size.QuadPart < 0 ||
        static_cast<uint64_t>(size.QuadPart) != expected_size) {
      ::CloseHandle(file);
      return false;
    }
    std::vector<UCHAR> hash_obj(object_len_);
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (!BCRYPT_SUCCESS(::BCryptCreateHash(
            alg_, &hash, hash_obj.data(), object_len_, nullptr, 0, 0))) {
      ::CloseHandle(file);
      return false;
    }
    std::vector<UCHAR> buf(65536);
    uint64_t total = 0;
    bool ok = true;
    while (true) {
      DWORD read = 0;
      if (!::ReadFile(file, buf.data(), static_cast<DWORD>(buf.size()), &read,
                      nullptr)) {
        ok = false;
        break;
      }
      if (read == 0) break;
      if (!BCRYPT_SUCCESS(::BCryptHashData(hash, buf.data(), read, 0))) {
        ok = false;
        break;
      }
      total += read;
    }
    UCHAR digest[32]{};
    if (ok && (total != expected_size ||
               !BCRYPT_SUCCESS(
                   ::BCryptFinishHash(hash, digest, sizeof(digest), 0)))) {
      ok = false;
    }
    ::BCryptDestroyHash(hash);
    ::CloseHandle(file);
    if (!ok) return false;
    return BytesToLowerHex(digest, sizeof(digest)) == expected_hex;
  }

 private:
  BCRYPT_ALG_HANDLE alg_ = nullptr;
  DWORD object_len_ = 0;
};

bool ReadManifest(const std::wstring& stage_dir,
                  std::vector<ManifestEntry>* entries) {
  DWORD stage_attrs = ::GetFileAttributesW(stage_dir.c_str());
  if (stage_attrs == INVALID_FILE_ATTRIBUTES ||
      !(stage_attrs & FILE_ATTRIBUTE_DIRECTORY) ||
      (stage_attrs & FILE_ATTRIBUTE_REPARSE_POINT)) {
    return false;
  }
  std::wstring manifest_path = stage_dir + L"\\manifest.txt";
  DWORD manifest_attrs = ::GetFileAttributesW(manifest_path.c_str());
  if (manifest_attrs == INVALID_FILE_ATTRIBUTES ||
      (manifest_attrs &
       (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) {
    return false;
  }
  std::string content;
  if (!ReadFileUtf8(manifest_path, &content) || content.empty() ||
      content.find('\0') != std::string::npos) {
    return false;
  }
  std::vector<ManifestEntry> parsed;
  std::unordered_set<std::wstring> seen;
  bool end_seen = false;
  bool has_exe = false;
  uint64_t expected_count = 0;
  size_t start = 0;
  while (start < content.size()) {
    size_t nl = content.find('\n', start);
    std::string line = (nl == std::string::npos)
                           ? content.substr(start)
                           : content.substr(start, nl - start);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (end_seen || line.empty()) return false;
    if (line.size() > 4 && line.compare(0, 4, "end ") == 0) {
      if (!ParseUint64(line.substr(4), &expected_count)) return false;
      end_seen = true;
    } else {
      if (line.size() <= 67 || line[64] != ' ') return false;
      std::string sha = line.substr(0, 64);
      for (char c : sha) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
      }
      size_t sp2 = line.find(' ', 65);
      if (sp2 == std::string::npos || sp2 == 65 || sp2 + 1 >= line.size()) {
        return false;
      }
      uint64_t size = 0;
      if (!ParseUint64(line.substr(65, sp2 - 65), &size)) return false;
      std::wstring rel = Widen(line.substr(sp2 + 1));
      if (!IsSafeRelativePath(rel) || rel.find(L'/') != std::wstring::npos ||
          ::_wcsicmp(rel.c_str(), L"manifest.txt") == 0) {
        return false;
      }
      std::wstring lower = ToLowerWide(rel);
      if (!seen.insert(lower).second) return false;
      if (lower == L"tsumiru.exe") has_exe = true;
      parsed.push_back({std::move(sha), size, std::move(rel)});
    }
    if (nl == std::string::npos) break;
    start = nl + 1;
  }
  if (!end_seen || parsed.size() != expected_count || !has_exe) return false;
  // Keep tsumiru.exe last so new DLLs land before the exe that imports them.
  std::stable_partition(parsed.begin(), parsed.end(),
                        [](const ManifestEntry& entry) {
                          return ::_wcsicmp(entry.relative.c_str(),
                                            L"tsumiru.exe") != 0;
                        });
  *entries = std::move(parsed);
  return true;
}

bool VerifyStage(const std::wstring& stage_dir,
                 const std::vector<ManifestEntry>& entries,
                 const Sha256Hasher& hasher) {
  for (const ManifestEntry& entry : entries) {
    std::wstring staged = stage_dir + L"\\" + entry.relative;
    if (!hasher.FileMatches(staged, entry.size, entry.sha256_hex)) {
      LogWide(L"stage verify failed: " + entry.relative);
      return false;
    }
  }
  return true;
}

void AppendPendingOld(const std::wstring& pending_old_path,
                      const std::wstring& rel_old) {
  std::string utf8 = Narrow(rel_old);
  if (utf8.empty()) return;
  HANDLE handle = ::CreateFileW(pending_old_path.c_str(), FILE_APPEND_DATA,
                                FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    LogFailure(L"pending-old open failed");
    return;
  }
  std::string line = utf8 + "\n";
  DWORD written = 0;
  if (!::WriteFile(handle, line.data(), static_cast<DWORD>(line.size()),
                   &written, nullptr)) {
    LogFailure(L"pending-old write failed");
  }
  ::CloseHandle(handle);
}

void DeleteBackupOrDefer(const std::wstring& backup_path,
                         const std::wstring& rel_old,
                         const std::wstring& pending_old_path) {
  ::SetFileAttributesW(backup_path.c_str(), FILE_ATTRIBUTE_NORMAL);
  if (::DeleteFileW(backup_path.c_str()) || IsMissing(::GetLastError())) return;
  LogFailure(L"deferred delete: " + rel_old);
  AppendPendingOld(pending_old_path, rel_old);
}

void DeleteDirectoryBestEffort(const std::wstring& path) {
  DWORD attrs = ::GetFileAttributesW(path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) return;
  if (attrs & FILE_ATTRIBUTE_REPARSE_POINT) return;
  if (!(attrs & FILE_ATTRIBUTE_DIRECTORY)) return;
  WIN32_FIND_DATAW found{};
  std::wstring pattern = path + L"\\*";
  HANDLE handle = ::FindFirstFileW(pattern.c_str(), &found);
  if (handle != INVALID_HANDLE_VALUE) {
    do {
      std::wstring name = found.cFileName;
      if (name == L"." || name == L"..") continue;
      if (found.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) continue;
      std::wstring child = path + L"\\" + name;
      if (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
        DeleteDirectoryBestEffort(child);
      } else {
        ::SetFileAttributesW(child.c_str(), FILE_ATTRIBUTE_NORMAL);
        ::DeleteFileW(child.c_str());
      }
    } while (::FindNextFileW(handle, &found));
    ::FindClose(handle);
  }
  ::SetFileAttributesW(path.c_str(), FILE_ATTRIBUTE_NORMAL);
  ::RemoveDirectoryW(path.c_str());
}

void CleanPendingOldFiles(const std::wstring& install_dir,
                          const std::wstring& pending_old_path) {
  std::string content;
  if (!ReadFileUtf8(pending_old_path, &content)) return;
  if (content.size() >= 3 && content[0] == '\xEF' && content[1] == '\xBB' &&
      content[2] == '\xBF') {
    content.erase(0, 3);
  }
  std::vector<std::wstring> remaining;
  size_t start = 0;
  while (start <= content.size()) {
    size_t end = content.find('\n', start);
    std::string line = (end == std::string::npos)
                           ? content.substr(start)
                           : content.substr(start, end - start);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (!line.empty()) {
      std::wstring rel = Widen(line);
      if (IsSafeRelativePath(rel) && EndsWithOld(rel)) {
        std::wstring full = install_dir + L"\\" + rel;
        DWORD attrs = ::GetFileAttributesW(full.c_str());
        bool skip = false;
        if (attrs == INVALID_FILE_ATTRIBUTES) {
          skip = IsMissing(::GetLastError());
        } else if (attrs & (FILE_ATTRIBUTE_DIRECTORY |
                            FILE_ATTRIBUTE_REPARSE_POINT)) {
          skip = true;
        } else {
          ::SetFileAttributesW(full.c_str(), FILE_ATTRIBUTE_NORMAL);
        }
        if (!skip && !::DeleteFileW(full.c_str()) &&
            !IsMissing(::GetLastError())) {
          bool dup = std::any_of(
              remaining.begin(), remaining.end(),
              [&](const std::wstring& existing) {
                return ::_wcsicmp(existing.c_str(), rel.c_str()) == 0;
              });
          if (!dup) remaining.push_back(std::move(rel));
        }
      }
    }
    if (end == std::string::npos) break;
    start = end + 1;
  }
  if (remaining.empty()) {
    ::SetFileAttributesW(pending_old_path.c_str(), FILE_ATTRIBUTE_NORMAL);
    ::DeleteFileW(pending_old_path.c_str());
    return;
  }
  std::string out;
  for (const std::wstring& rel : remaining) {
    out += Narrow(rel);
    out += "\n";
  }
  WriteFileUtf8(pending_old_path, out);
}

bool LaunchInstalled(const std::wstring& install_dir) {
  std::wstring exe = install_dir + L"\\tsumiru.exe";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION info{};
  std::wstring command = L"\"" + exe + L"\"";
  if (!::CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE,
                        0, nullptr, install_dir.c_str(), &startup, &info)) {
    LogFailure(L"launch failed");
    return false;
  }
  ::CloseHandle(info.hProcess);
  ::CloseHandle(info.hThread);
  return true;
}

RecoveryResult FailRecoveryClosed(const char* reason) {
  Log(std::string("recovery: fail closed: ") + reason);
  ::MessageBoxW(nullptr, kRecoveryErrorMessage, L"Tsumiru",
                MB_OK | MB_ICONERROR);
  return RecoveryResult::kFailed;
}

int RunFinisher(const std::wstring& install_dir, DWORD timeout_ms) {
  UpdatePaths paths(install_dir);
  LogGuard log_guard(paths.log);
  Log("finish-update install=" + Narrow(install_dir));

  MutexGuard mutex(InstanceMutexName(install_dir), timeout_ms);
  std::vector<std::wstring> prepared;
  auto abort = [&]() {
    DeleteFilesBestEffort(prepared);
    mutex.Release();
    LaunchInstalled(install_dir);
    return kExitFailed;
  };
  if (mutex.handle == nullptr) {
    LogFailure(L"CreateMutexW failed");
    return abort();
  }
  if (!mutex.owned) {
    Log("mutex wait failed: " + std::to_string(mutex.wait_result));
    return mutex.wait_result == WAIT_TIMEOUT ? kExitTimeout : kExitFailed;
  }

  std::vector<ManifestEntry> entries;
  Sha256Hasher hasher;
  if (!ReadManifest(paths.stage_dir, &entries) || !hasher.Init() ||
      !VerifyStage(paths.stage_dir, entries, hasher)) {
    Log("stage manifest invalid or verification failed");
    return abort();
  }

  prepared.reserve(entries.size());
  for (const ManifestEntry& entry : entries) {
    std::wstring source = paths.stage_dir + L"\\" + entry.relative;
    std::wstring tmp = install_dir + L"\\" + entry.relative + L".new";
    if (!CopyAndFlush(source, tmp)) {
      LogFailure(L"prepare failed: " + entry.relative);
      return abort();
    }
    prepared.push_back(tmp);
    if (!hasher.FileMatches(tmp, entry.size, entry.sha256_hex)) {
      LogWide(L"prepare verify failed: " + entry.relative);
      return abort();
    }
  }

  if (!CreateMarkerFile(paths.marker)) {
    LogFailure(L"create marker failed");
    return abort();
  }

  std::vector<JournalEntry> journal;
  journal.reserve(entries.size());
  bool failed = false;
  bool rollback_ok = true;
  for (const ManifestEntry& entry : entries) {
    std::wstring target = install_dir + L"\\" + entry.relative;
    std::wstring tmp = target + L".new";
    std::wstring backup = target + L".old";
    bool exists = PathExists(target);
    if (exists && !MoveWriteThrough(target, backup)) {
      LogFailure(L"backup failed: " + entry.relative);
      failed = true;
      break;
    }
    if (!MoveWriteThrough(tmp, target)) {
      LogFailure(L"commit failed: " + entry.relative);
      if (exists && !MoveWriteThrough(backup, target)) {
        LogFailure(L"restore failed: " + entry.relative);
        rollback_ok = false;
      }
      failed = true;
      break;
    }
    journal.push_back({entry.relative, exists});
  }
  Log("summary staged=" + std::to_string(entries.size()) +
      " replaced=" + std::to_string(journal.size()) +
      " failed=" + std::to_string(failed ? 1 : 0));

  if (failed) {
    for (auto it = journal.rbegin(); it != journal.rend(); ++it) {
      std::wstring target = install_dir + L"\\" + it->relative;
      std::wstring backup = target + L".old";
      if (it->had_old) {
        if (!MoveWriteThrough(backup, target)) {
          LogFailure(L"rollback restore failed: " + it->relative);
          rollback_ok = false;
        }
      } else {
        ::SetFileAttributesW(target.c_str(), FILE_ATTRIBUTE_NORMAL);
        if (!::DeleteFileW(target.c_str()) && !IsMissing(::GetLastError())) {
          LogFailure(L"rollback delete failed: " + it->relative);
          rollback_ok = false;
        }
      }
    }
    if (rollback_ok) {
      if (!DeleteMarker(paths.marker)) LogFailure(L"delete marker failed");
    } else {
      Log("rollback incomplete, keeping swapping marker");
    }
    return abort();
  }

  for (const JournalEntry& entry : journal) {
    if (!entry.had_old) continue;
    std::wstring rel_old = entry.relative + L".old";
    DeleteBackupOrDefer(install_dir + L"\\" + rel_old, rel_old,
                        paths.pending_old);
  }
  if (!DeleteMarker(paths.marker)) LogFailure(L"delete marker failed");
  mutex.Release();
  LaunchInstalled(install_dir);
  return 0;
}

}  // namespace

bool MaybeRunUpdateFinisher(int* exit_code) {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return false;
  DWORD timeout_ms = 60000;
  bool finishing = false;
  bool bad_arg = false;
  for (int i = 1; i < argc; ++i) {
    std::wstring arg = argv[i];
    if (arg == L"--finish-update") {
      finishing = true;
    } else if (arg == L"--wait-timeout-ms") {
      if (i + 1 >= argc || !ParsePositiveDword(argv[++i], &timeout_ms)) {
        bad_arg = true;
      }
    }
  }
  ::LocalFree(argv);
  if (!finishing) return false;
  std::wstring running_exe;
  std::wstring install_dir;
  if (bad_arg || timeout_ms == 0 || !GetRunningExePath(&running_exe) ||
      !InstallDirFromExePath(running_exe, true, &install_dir)) {
    *exit_code = kExitFailed;
    return true;
  }
  *exit_code = RunFinisher(install_dir, timeout_ms);
  return true;
}

bool AcquireInstanceOrExit() {
  std::wstring running_exe;
  std::wstring install_dir;
  if (!GetRunningExePath(&running_exe) ||
      !InstallDirFromExePath(running_exe, false, &install_dir)) {
    return false;
  }
  std::wstring mutex_name = InstanceMutexName(install_dir);
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, mutex_name.c_str());
  DWORD err = ::GetLastError();
  if (mutex == nullptr) return false;
  if (err == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    ULONGLONG deadline = ::GetTickCount64() + 5000;
    while (true) {
      if (FocusExistingInstance(running_exe)) break;
      if (::GetTickCount64() >= deadline) break;
      ::Sleep(250);
    }
    return false;
  }
  g_instance_mutex = mutex;
  return true;
}

RecoveryResult MaybeRecoverInterruptedUpdate() {
  std::wstring running_exe;
  std::wstring install_dir;
  if (!GetRunningExePath(&running_exe) ||
      !InstallDirFromExePath(running_exe, false, &install_dir)) {
    return FailRecoveryClosed("exe path");
  }
  UpdatePaths paths(install_dir);

  DWORD marker_attrs = ::GetFileAttributesW(paths.marker.c_str());
  if (marker_attrs == INVALID_FILE_ATTRIBUTES && IsMissing(::GetLastError())) {
    CleanPendingOldFiles(install_dir, paths.pending_old);
    std::vector<ManifestEntry> entries;
    if (ReadManifest(paths.stage_dir, &entries)) {
      for (const ManifestEntry& entry : entries) {
        DeleteFileBestEffort(install_dir + L"\\" + entry.relative + L".new");
      }
    }
    DeleteDirectoryBestEffort(paths.stage_dir);
    DeleteDirectoryBestEffort(paths.incoming_dir);
    return RecoveryResult::kNone;
  }

  LogGuard log_guard(paths.log);
  Log("recovery: swapping marker detected");

  std::vector<ManifestEntry> entries;
  Sha256Hasher hasher;
  if (!ReadManifest(paths.stage_dir, &entries) || !hasher.Init() ||
      !VerifyStage(paths.stage_dir, entries, hasher)) {
    return FailRecoveryClosed("invalid or missing stage");
  }

  size_t replaced = 0;
  size_t unchanged = 0;
  for (const ManifestEntry& entry : entries) {
    std::wstring source = paths.stage_dir + L"\\" + entry.relative;
    std::wstring target = install_dir + L"\\" + entry.relative;
    std::wstring tmp = target + L".new";
    std::wstring backup = target + L".old";
    if (hasher.FileMatches(target, entry.size, entry.sha256_hex)) {
      ++unchanged;
      continue;
    }
    if (!CopyAndFlush(source, tmp)) {
      LogFailure(L"recovery: prepare failed: " + entry.relative);
      return FailRecoveryClosed("prepare failed");
    }
    if (!hasher.FileMatches(tmp, entry.size, entry.sha256_hex)) {
      LogWide(L"recovery: prepare verify failed: " + entry.relative);
      DeleteFileBestEffort(tmp);
      return FailRecoveryClosed("prepare failed");
    }
    bool target_existed = PathExists(target);
    if (target_existed && !MoveWriteThrough(target, backup)) {
      LogFailure(L"recovery: backup failed: " + entry.relative);
      DeleteFileBestEffort(tmp);
      return FailRecoveryClosed("backup failed");
    }
    if (!MoveWriteThrough(tmp, target)) {
      LogFailure(L"recovery: commit failed: " + entry.relative);
      if (target_existed && !MoveWriteThrough(backup, target)) {
        LogFailure(L"recovery: restore failed: " + entry.relative);
      }
      DeleteFileBestEffort(tmp);
      return FailRecoveryClosed("commit failed");
    }
    ++replaced;
  }
  Log("recovery: summary staged=" + std::to_string(entries.size()) +
      " replaced=" + std::to_string(replaced) +
      " unchanged=" + std::to_string(unchanged));

  for (const ManifestEntry& entry : entries) {
    std::wstring rel_old = entry.relative + L".old";
    DeleteFileBestEffort(install_dir + L"\\" + entry.relative + L".new");
    DeleteBackupOrDefer(install_dir + L"\\" + rel_old, rel_old,
                        paths.pending_old);
  }
  if (!DeleteMarker(paths.marker)) {
    LogFailure(L"recovery: delete marker failed");
    return FailRecoveryClosed("delete marker failed");
  }
  ReleaseInstanceMutex();
  if (!LaunchInstalled(install_dir)) {
    return FailRecoveryClosed("relaunch failed");
  }
  return RecoveryResult::kRelaunched;
}
