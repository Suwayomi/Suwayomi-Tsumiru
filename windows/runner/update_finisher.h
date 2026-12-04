#pragma once

enum class RecoveryResult {
  kNone,
  kRelaunched,
  kFailed,
};

bool MaybeRunUpdateFinisher(int* exit_code);
bool AcquireInstanceOrExit();
RecoveryResult MaybeRecoverInterruptedUpdate();
