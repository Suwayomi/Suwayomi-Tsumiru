/// First delay before a failed check runs again, doubled after each failure
/// in a row up to [checkRetryMax].
const checkRetryDelay = Duration(seconds: 5);
const checkRetryMax = Duration(minutes: 5);

/// Spaces out the attempts of a check that retries by itself.
class CheckRetryBackoff {
  int _failures = 0;

  Duration nextDelay() {
    // Past 6 doublings the delay is over the maximum.
    final delay = checkRetryDelay * (1 << (_failures < 6 ? _failures : 6));
    _failures++;
    return delay < checkRetryMax ? delay : checkRetryMax;
  }

  void succeeded() => _failures = 0;
}
