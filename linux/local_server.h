#ifndef TSUMIRU_LINUX_LOCAL_SERVER_H_
#define TSUMIRU_LINUX_LOCAL_SERVER_H_

#include <flutter_linux/flutter_linux.h>

void tsumiru_local_server_register(FlBinaryMessenger* messenger);
void tsumiru_local_server_shutdown_all();

#endif  // TSUMIRU_LINUX_LOCAL_SERVER_H_
