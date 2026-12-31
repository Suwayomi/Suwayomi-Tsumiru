import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Counts the requests the server refused because the account lacks a
/// permission. The permissions the app knows are then out of date.
class PermissionRefusals extends Notifier<int> {
  @override
  int build() => 0;

  void add() => state++;
}

final permissionRefusalsProvider = NotifierProvider<PermissionRefusals, int>(
  PermissionRefusals.new,
);
