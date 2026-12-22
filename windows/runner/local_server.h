#ifndef TSUMIRU_WINDOWS_LOCAL_SERVER_H_
#define TSUMIRU_WINDOWS_LOCAL_SERVER_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <thread>

constexpr UINT kWmLocalServerStopped = WM_APP + 101;

class LocalServerBridge {
 public:
  LocalServerBridge(flutter::BinaryMessenger* messenger, HWND owner_hwnd);
  ~LocalServerBridge();

  void ShutdownSync();
  void HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void HandleStart(
      const flutter::EncodableMap& args,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  bool IsAlive(DWORD pid);
  void JoinStopThread();
  HANDLE EnsureJobObject();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND owner_hwnd_ = nullptr;
  std::atomic<bool> shutting_down_{false};
  std::mutex mutex_;
  std::thread stop_thread_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      pending_stop_result_;
  HANDLE job_object_ = nullptr;
  HANDLE child_process_ = nullptr;
  DWORD child_pid_ = 0;
};

#endif  // TSUMIRU_WINDOWS_LOCAL_SERVER_H_
