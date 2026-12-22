#include "local_server.h"

#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

namespace {

std::mutex g_console_mutex;

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return std::wstring();
  int needed = MultiByteToWideChar(CP_UTF8, 0, input.data(),
                                   static_cast<int>(input.size()), nullptr, 0);
  if (needed <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      out.data(), needed);
  return out;
}

std::wstring QuoteWin32Arg(const std::wstring& arg) {
  if (!arg.empty() &&
      arg.find_first_of(L" \t\n\v\"") == std::wstring::npos) {
    return arg;
  }
  std::wstring out = L"\"";
  size_t backslashes = 0;
  for (wchar_t ch : arg) {
    if (ch == L'\\') {
      backslashes++;
    } else if (ch == L'"') {
      out.append(backslashes * 2 + 1, L'\\');
      out.push_back(L'"');
      backslashes = 0;
    } else {
      if (backslashes > 0) {
        out.append(backslashes, L'\\');
        backslashes = 0;
      }
      out.push_back(ch);
    }
  }
  if (backslashes > 0) out.append(backslashes * 2, L'\\');
  out.push_back(L'"');
  return out;
}

const flutter::EncodableValue* Lookup(const flutter::EncodableMap& map,
                                      const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return nullptr;
  return &it->second;
}

void StopHandleBlocking(HANDLE target, DWORD pid, DWORD timeout_ms) {
  if (target == nullptr) return;
  if (WaitForSingleObject(target, 0) == WAIT_TIMEOUT) {
    {
      std::lock_guard<std::mutex> console_lock(g_console_mutex);
      FreeConsole();
      if (AttachConsole(pid)) {
        SetConsoleCtrlHandler(nullptr, TRUE);
        GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0);
        WaitForSingleObject(target, timeout_ms);
        FreeConsole();
        SetConsoleCtrlHandler(nullptr, FALSE);
      }
    }
    if (WaitForSingleObject(target, 0) == WAIT_TIMEOUT) {
      TerminateProcess(target, 1);
      WaitForSingleObject(target, 2000);
    }
  }
  CloseHandle(target);
}

}  // namespace

LocalServerBridge::LocalServerBridge(flutter::BinaryMessenger* messenger,
                                     HWND owner_hwnd)
    : owner_hwnd_(owner_hwnd) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "tsumiru/local_server",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

LocalServerBridge::~LocalServerBridge() {
  ShutdownSync();
  std::lock_guard<std::mutex> lock(mutex_);
  if (child_process_ != nullptr) {
    CloseHandle(child_process_);
    child_process_ = nullptr;
  }
  if (job_object_ != nullptr) {
    CloseHandle(job_object_);
    job_object_ = nullptr;
  }
}

void LocalServerBridge::JoinStopThread() {
  if (stop_thread_.joinable()) {
    stop_thread_.join();
  }
  if (pending_stop_result_) {
    if (!shutting_down_.load()) {
      pending_stop_result_->Success();
    }
    pending_stop_result_.reset();
  }
}

void LocalServerBridge::HandleWindowMessage(UINT message, WPARAM wparam,
                                            LPARAM lparam) {
  if (message != kWmLocalServerStopped) return;
  if (stop_thread_.joinable()) {
    stop_thread_.join();
  }
  if (pending_stop_result_) {
    if (!shutting_down_.load()) {
      pending_stop_result_->Success();
    }
    pending_stop_result_.reset();
  }
}

HANDLE LocalServerBridge::EnsureJobObject() {
  if (job_object_ != nullptr) return job_object_;
  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job == nullptr) return nullptr;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
  info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info,
                               sizeof(info))) {
    CloseHandle(job);
    return nullptr;
  }
  job_object_ = job;
  return job_object_;
}

void LocalServerBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& name = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (name == "start") {
    if (!args) {
      result->Error("bad_args", "Expected map");
      return;
    }
    HandleStart(*args, std::move(result));
    return;
  }

  if (name == "isAlive") {
    DWORD pid = 0;
    if (args) {
      if (const auto* v = Lookup(*args, "pid")) {
        pid = static_cast<DWORD>(v->LongValue());
      }
    }
    result->Success(flutter::EncodableValue(IsAlive(pid)));
    return;
  }

  if (name == "stop") {
    DWORD target_pid = 0;
    DWORD timeout_ms = 6000;
    if (args) {
      if (const auto* v = Lookup(*args, "pid")) {
        target_pid = static_cast<DWORD>(v->LongValue());
      }
      if (const auto* t = Lookup(*args, "timeoutMs")) {
        timeout_ms = static_cast<DWORD>(t->LongValue());
      }
    }
    std::wstring expected_exe;
    if (args) {
      if (const auto* exe_val = Lookup(*args, "expectedExecutable");
          exe_val && std::holds_alternative<std::string>(*exe_val)) {
        expected_exe = Utf8ToWide(std::get<std::string>(*exe_val));
      }
    }
    JoinStopThread();
    HANDLE dup_handle = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (child_process_ != nullptr && child_pid_ == target_pid) {
        DuplicateHandle(GetCurrentProcess(), child_process_,
                        GetCurrentProcess(), &dup_handle, 0, FALSE,
                        DUPLICATE_SAME_ACCESS);
        CloseHandle(child_process_);
        child_process_ = nullptr;
        child_pid_ = 0;
      }
    }
    pending_stop_result_ = std::move(result);
    HWND hwnd = owner_hwnd_;
    stop_thread_ = std::thread(
        [target_pid, timeout_ms, dup_handle, hwnd, expected_exe]() {
          HANDLE target = dup_handle;
          if (target == nullptr && target_pid != 0 && !expected_exe.empty()) {
            HANDLE candidate = OpenProcess(
                SYNCHRONIZE | PROCESS_TERMINATE |
                    PROCESS_QUERY_LIMITED_INFORMATION,
                FALSE, target_pid);
            if (candidate != nullptr) {
              std::wstring image_buf(1024, L'\0');
              DWORD image_len = static_cast<DWORD>(image_buf.size());
              if (QueryFullProcessImageNameW(candidate, 0, image_buf.data(),
                                             &image_len) &&
                  CompareStringOrdinal(image_buf.c_str(),
                                       static_cast<int>(image_len),
                                       expected_exe.c_str(),
                                       static_cast<int>(expected_exe.size()),
                                       TRUE) == CSTR_EQUAL) {
                target = candidate;
              } else {
                CloseHandle(candidate);
              }
            }
          }
          StopHandleBlocking(target, target_pid, timeout_ms);
          if (hwnd != nullptr) {
            PostMessageW(hwnd, kWmLocalServerStopped, 0, 0);
          }
        });
    return;
  }

  result->NotImplemented();
}

void LocalServerBridge::HandleStart(
    const flutter::EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* exec_val = Lookup(args, "executable");
  if (!exec_val || !std::holds_alternative<std::string>(*exec_val)) {
    result->Error("bad_args", "Missing executable");
    return;
  }
  JoinStopThread();
  {
    HANDLE prior = nullptr;
    DWORD prior_pid = 0;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (child_process_ != nullptr) {
        prior = child_process_;
        prior_pid = child_pid_;
        child_process_ = nullptr;
        child_pid_ = 0;
      }
    }
    if (prior != nullptr) {
      StopHandleBlocking(prior, prior_pid, 2000);
    }
  }

  std::wstring executable = Utf8ToWide(std::get<std::string>(*exec_val));
  std::wstring cmdline = QuoteWin32Arg(executable);

  if (const auto* args_val = Lookup(args, "arguments")) {
    if (const auto* list = std::get_if<flutter::EncodableList>(args_val)) {
      for (const auto& item : *list) {
        if (const auto* s = std::get_if<std::string>(&item)) {
          cmdline.push_back(L' ');
          cmdline.append(QuoteWin32Arg(Utf8ToWide(*s)));
        }
      }
    }
  }

  std::wstring cwd;
  if (const auto* cwd_val = Lookup(args, "workingDirectory")) {
    if (const auto* s = std::get_if<std::string>(cwd_val)) {
      cwd = Utf8ToWide(*s);
    }
  }

  std::wstring log_path;
  if (const auto* log_val = Lookup(args, "logPath")) {
    if (const auto* s = std::get_if<std::string>(log_val)) {
      log_path = Utf8ToWide(*s);
    }
  }

  std::vector<wchar_t> env_block;
  bool use_custom_env = false;
  if (const auto* env_val = Lookup(args, "environment")) {
    if (const auto* env_map = std::get_if<flutter::EncodableMap>(env_val)) {
      std::vector<std::pair<std::wstring, std::wstring>> pairs;
      for (const auto& entry : *env_map) {
        const auto* k = std::get_if<std::string>(&entry.first);
        const auto* v = std::get_if<std::string>(&entry.second);
        if (!k || !v || k->empty()) continue;
        pairs.emplace_back(Utf8ToWide(*k), Utf8ToWide(*v));
      }
      if (!pairs.empty()) {
        // CreateProcessW requires Unicode environment blocks sorted case-insensitively.
        std::sort(pairs.begin(), pairs.end(), [](const auto& a, const auto& b) {
          return CompareStringOrdinal(
                     a.first.c_str(), static_cast<int>(a.first.size()),
                     b.first.c_str(), static_cast<int>(b.first.size()), TRUE) ==
                 CSTR_LESS_THAN;
        });
        use_custom_env = true;
        for (const auto& kv : pairs) {
          env_block.insert(env_block.end(), kv.first.begin(), kv.first.end());
          env_block.push_back(L'=');
          env_block.insert(env_block.end(), kv.second.begin(), kv.second.end());
          env_block.push_back(L'\0');
        }
        env_block.push_back(L'\0');
      }
    }
  }

  HANDLE log_handle = INVALID_HANDLE_VALUE;
  HANDLE nul_handle = INVALID_HANDLE_VALUE;
  SECURITY_ATTRIBUTES sa = {};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  if (!log_path.empty()) {
    log_handle = CreateFileW(log_path.c_str(), FILE_APPEND_DATA,
                             FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                             OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  }
  nul_handle = CreateFileW(L"NUL", GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);

  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  if (log_handle != INVALID_HANDLE_VALUE) {
    si.dwFlags |= STARTF_USESTDHANDLES;
    si.hStdInput = nul_handle != INVALID_HANDLE_VALUE ? nul_handle : nullptr;
    si.hStdOutput = log_handle;
    si.hStdError = log_handle;
  }

  PROCESS_INFORMATION pi = {};
  std::vector<wchar_t> mutable_cmd(cmdline.begin(), cmdline.end());
  mutable_cmd.push_back(L'\0');

  // Omit CREATE_NEW_PROCESS_GROUP so HotSpot receives CTRL_C_EVENT on shutdown.
  DWORD flags = CREATE_NO_WINDOW | CREATE_SUSPENDED |
                (use_custom_env ? CREATE_UNICODE_ENVIRONMENT : 0);
  BOOL ok = CreateProcessW(
      executable.c_str(), mutable_cmd.data(), nullptr, nullptr,
      (si.dwFlags & STARTF_USESTDHANDLES) != 0 ? TRUE : FALSE, flags,
      use_custom_env ? env_block.data() : nullptr,
      cwd.empty() ? nullptr : cwd.c_str(), &si, &pi);

  if (log_handle != INVALID_HANDLE_VALUE) CloseHandle(log_handle);
  if (nul_handle != INVALID_HANDLE_VALUE) CloseHandle(nul_handle);

  if (!ok) {
    result->Error("spawn_failed", "CreateProcessW failed");
    return;
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    HANDLE job = EnsureJobObject();
    if (job != nullptr) {
      AssignProcessToJobObject(job, pi.hProcess);
    }
    child_process_ = pi.hProcess;
    child_pid_ = pi.dwProcessId;
  }
  ResumeThread(pi.hThread);
  CloseHandle(pi.hThread);

  result->Success(flutter::EncodableValue(static_cast<int64_t>(pi.dwProcessId)));
}

bool LocalServerBridge::IsAlive(DWORD pid) {
  if (pid == 0) return false;
  std::lock_guard<std::mutex> lock(mutex_);
  if (child_process_ != nullptr && child_pid_ == pid) {
    return WaitForSingleObject(child_process_, 0) == WAIT_TIMEOUT;
  }
  HANDLE proc = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                            FALSE, pid);
  if (proc == nullptr) return false;
  DWORD exit_code = 0;
  bool alive = GetExitCodeProcess(proc, &exit_code) && exit_code == STILL_ACTIVE;
  CloseHandle(proc);
  return alive;
}

void LocalServerBridge::ShutdownSync() {
  shutting_down_.store(true);
  JoinStopThread();
  HANDLE target = nullptr;
  DWORD pid = 0;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (child_process_ != nullptr && child_pid_ != 0) {
      target = child_process_;
      pid = child_pid_;
      child_process_ = nullptr;
      child_pid_ = 0;
    }
  }
  if (target != nullptr) {
    StopHandleBlocking(target, pid, 4000);
  }
}
