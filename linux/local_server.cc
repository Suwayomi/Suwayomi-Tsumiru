#include "local_server.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

std::mutex g_pid_mutex;
pid_t g_tracked_pid = -1;
std::mutex g_stop_thread_mutex;
std::thread g_stop_thread;
std::atomic<bool> g_shutting_down{false};

bool is_tracked_pid_alive(pid_t pid) {
  std::lock_guard<std::mutex> lock(g_pid_mutex);
  if (pid <= 0 || pid != g_tracked_pid) return false;
  int status = 0;
  pid_t waited = waitpid(pid, &status, WNOHANG);
  if (waited == pid || (waited < 0 && errno == ECHILD)) {
    g_tracked_pid = -1;
    return false;
  }
  return kill(pid, 0) == 0;
}

void stop_tracked_pid_blocking(pid_t pid, int timeout_ms) {
  if (!is_tracked_pid_alive(pid)) return;
  kill(pid, SIGTERM);

  const auto deadline =
      std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
  while (std::chrono::steady_clock::now() < deadline) {
    if (!is_tracked_pid_alive(pid)) return;
    usleep(50 * 1000);
  }
  if (is_tracked_pid_alive(pid)) {
    kill(pid, SIGKILL);
    waitpid(pid, nullptr, 0);
    std::lock_guard<std::mutex> lock(g_pid_mutex);
    if (g_tracked_pid == pid) g_tracked_pid = -1;
  }
}

void join_stop_thread() {
  std::thread to_join;
  {
    std::lock_guard<std::mutex> lock(g_stop_thread_mutex);
    if (g_stop_thread.joinable()) {
      to_join = std::move(g_stop_thread);
    }
  }
  if (to_join.joinable()) to_join.join();
}

struct StopCallbackData {
  FlMethodCall* method_call;
};

gboolean respond_stop_on_main(gpointer user_data) {
  auto* data = static_cast<StopCallbackData*>(user_data);
  if (!g_shutting_down.load()) {
    fl_method_call_respond_success(data->method_call, nullptr, nullptr);
  }
  g_object_unref(data->method_call);
  delete data;
  return G_SOURCE_REMOVE;
}

void handle_start(FlMethodCall* method_call, FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(method_call, "bad_args", "Expected map",
                                 nullptr, nullptr);
    return;
  }
  FlValue* exec_val = fl_value_lookup_string(args, "executable");
  FlValue* args_val = fl_value_lookup_string(args, "arguments");
  FlValue* cwd_val = fl_value_lookup_string(args, "workingDirectory");
  FlValue* env_val = fl_value_lookup_string(args, "environment");
  FlValue* log_val = fl_value_lookup_string(args, "logPath");
  if (exec_val == nullptr || fl_value_get_type(exec_val) != FL_VALUE_TYPE_STRING) {
    fl_method_call_respond_error(method_call, "bad_args", "Missing executable",
                                 nullptr, nullptr);
    return;
  }

  std::string executable = fl_value_get_string(exec_val);
  std::string cwd = (cwd_val != nullptr && fl_value_get_type(cwd_val) == FL_VALUE_TYPE_STRING)
                        ? fl_value_get_string(cwd_val)
                        : "";
  std::string log_path = (log_val != nullptr && fl_value_get_type(log_val) == FL_VALUE_TYPE_STRING)
                             ? fl_value_get_string(log_val)
                             : "";

  std::vector<std::string> argv_storage;
  argv_storage.push_back(executable);
  if (args_val != nullptr && fl_value_get_type(args_val) == FL_VALUE_TYPE_LIST) {
    size_t len = fl_value_get_length(args_val);
    for (size_t i = 0; i < len; ++i) {
      FlValue* item = fl_value_get_list_value(args_val, i);
      if (item != nullptr && fl_value_get_type(item) == FL_VALUE_TYPE_STRING) {
        argv_storage.emplace_back(fl_value_get_string(item));
      }
    }
  }

  std::vector<std::string> env_storage;
  bool use_custom_env = false;
  if (env_val != nullptr && fl_value_get_type(env_val) == FL_VALUE_TYPE_MAP) {
    use_custom_env = true;
    size_t len = fl_value_get_length(env_val);
    for (size_t i = 0; i < len; ++i) {
      FlValue* k = fl_value_get_map_key(env_val, i);
      FlValue* v = fl_value_get_map_value(env_val, i);
      if (k != nullptr && v != nullptr &&
          fl_value_get_type(k) == FL_VALUE_TYPE_STRING &&
          fl_value_get_type(v) == FL_VALUE_TYPE_STRING) {
        env_storage.emplace_back(std::string(fl_value_get_string(k)) + "=" +
                                 fl_value_get_string(v));
      }
    }
  }

  std::vector<char*> argv_ptrs;
  argv_ptrs.reserve(argv_storage.size() + 1);
  for (auto& s : argv_storage) argv_ptrs.push_back(s.data());
  argv_ptrs.push_back(nullptr);

  std::vector<char*> env_ptrs;
  if (use_custom_env) {
    env_ptrs.reserve(env_storage.size() + 1);
    for (auto& s : env_storage) env_ptrs.push_back(s.data());
    env_ptrs.push_back(nullptr);
  }

  join_stop_thread();
  pid_t prior_pid = -1;
  {
    std::lock_guard<std::mutex> lock(g_pid_mutex);
    prior_pid = g_tracked_pid;
  }
  if (prior_pid > 0) {
    stop_tracked_pid_blocking(prior_pid, 2000);
  }

  long max_fd = sysconf(_SC_OPEN_MAX);
  if (max_fd < 0 || max_fd > 4096) max_fd = 4096;

  pid_t parent_pid = getpid();
  pid_t child = fork();
  if (child < 0) {
    fl_method_call_respond_error(method_call, "fork_failed", "fork() failed",
                                 nullptr, nullptr);
    return;
  }

  if (child == 0) {
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    // Close the window where parent exited before prctl ran.
    if (getppid() != parent_pid) {
      _exit(1);
    }
    if (!cwd.empty()) {
      if (chdir(cwd.c_str()) != 0) _exit(126);
    }
    int devnull = open("/dev/null", O_RDONLY);
    if (devnull >= 0) {
      dup2(devnull, STDIN_FILENO);
      if (devnull > STDERR_FILENO) close(devnull);
    }
    if (!log_path.empty()) {
      int log_fd = open(log_path.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0644);
      if (log_fd >= 0) {
        dup2(log_fd, STDOUT_FILENO);
        dup2(log_fd, STDERR_FILENO);
        if (log_fd > STDERR_FILENO) close(log_fd);
      }
    }
    for (int fd = 3; fd < static_cast<int>(max_fd); ++fd) {
      close(fd);
    }
    if (use_custom_env) {
      execve(executable.c_str(), argv_ptrs.data(), env_ptrs.data());
    } else {
      execv(executable.c_str(), argv_ptrs.data());
    }
    _exit(127);
  }

  {
    std::lock_guard<std::mutex> lock(g_pid_mutex);
    g_tracked_pid = child;
  }
  g_autoptr(FlValue) result = fl_value_new_int(static_cast<int64_t>(child));
  fl_method_call_respond_success(method_call, result, nullptr);
}

void local_server_method_call(FlMethodChannel*, FlMethodCall* method_call,
                              gpointer) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "start") == 0) {
    handle_start(method_call, args);
    return;
  }
  if (g_strcmp0(method, "isAlive") == 0) {
    pid_t pid = -1;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v = fl_value_lookup_string(args, "pid");
      if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
        pid = static_cast<pid_t>(fl_value_get_int(v));
      }
    }
    g_autoptr(FlValue) result = fl_value_new_bool(is_tracked_pid_alive(pid));
    fl_method_call_respond_success(method_call, result, nullptr);
    return;
  }
  if (g_strcmp0(method, "stop") == 0) {
    pid_t pid = -1;
    int timeout_ms = 6000;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v = fl_value_lookup_string(args, "pid");
      if (v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_INT) {
        pid = static_cast<pid_t>(fl_value_get_int(v));
      }
      FlValue* t = fl_value_lookup_string(args, "timeoutMs");
      if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_INT) {
        timeout_ms = static_cast<int>(fl_value_get_int(t));
      }
    }
    join_stop_thread();
    g_object_ref(method_call);
    std::lock_guard<std::mutex> lock(g_stop_thread_mutex);
    g_stop_thread = std::thread([pid, timeout_ms, method_call]() {
      stop_tracked_pid_blocking(pid, timeout_ms);
      auto* data = new StopCallbackData{method_call};
      g_idle_add(respond_stop_on_main, data);
    });
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

}  // namespace

void tsumiru_local_server_register(FlBinaryMessenger* messenger) {
  g_shutting_down.store(false);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "tsumiru/local_server", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel, local_server_method_call, nullptr, nullptr);
  g_object_unref(channel);
}

void tsumiru_local_server_shutdown_all() {
  g_shutting_down.store(true);
  join_stop_thread();
  pid_t pid = -1;
  {
    std::lock_guard<std::mutex> lock(g_pid_mutex);
    pid = g_tracked_pid;
  }
  if (pid > 0) {
    stop_tracked_pid_blocking(pid, 4000);
  }
}
