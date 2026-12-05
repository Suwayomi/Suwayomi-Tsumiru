import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart' as l;
import 'package:logger/web.dart';

import '../crash/diagnostics.dart';
import '../crash/redact_tokens.dart';

class ReleaseLogFilter extends l.LogFilter {
  ReleaseLogFilter({this.isDebug = kDebugMode});

  final bool isDebug;

  @override
  bool shouldLog(l.LogEvent event) =>
      (isDebug || event.level >= l.Level.warning) && event.level >= level!;
}

class Logger {
  static final l.Logger _logger = l.Logger(
    filter: ReleaseLogFilter(),
    printer: l.PrettyPrinter(
      errorMethodCount: 30,
      printEmojis: false,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
    output: MyConsoleOutput(),
  );

  const Logger._();

  static l.Logger get instance => _logger;
}

l.Logger get logger => Logger.instance;

class MyConsoleOutput extends ConsoleOutput {
  @override
  void output(OutputEvent event) {
    for (final line in event.lines) {
      debugPrint(redactTokens(line));
    }
    // Persist warnings/errors so background and release failures appear in the copied crash log;
    // detailed diagnostics add info messages.
    if (event.level == l.Level.warning ||
        event.level == l.Level.error ||
        event.level == l.Level.fatal ||
        (detailedDiagnostics && event.level == l.Level.info)) {
      recordDiagnostic(_formatDiagnostic(event.origin));
    }
  }
}

String _formatDiagnostic(l.LogEvent origin) {
  final raw = origin.message is Function
      ? (origin.message as Function)()
      : origin.message;
  final buf = StringBuffer(
    '[${origin.time.toIso8601String()}] [${origin.level.name}] $raw\n',
  );
  if (origin.error != null) buf.writeln(origin.error);
  if (origin.stackTrace != null) {
    buf.writeln(origin.stackTrace.toString().trimRight());
  }
  return redactTokens(buf.toString());
}
