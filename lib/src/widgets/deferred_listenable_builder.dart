import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

class DeferredListenableBuilder extends StatefulWidget {
  const DeferredListenableBuilder({
    super.key,
    required this.listenable,
    required this.builder,
    this.child,
  });

  final Listenable listenable;
  final TransitionBuilder builder;
  final Widget? child;

  @override
  State<DeferredListenableBuilder> createState() =>
      _DeferredListenableBuilderState();
}

class _DeferredListenableBuilderState extends State<DeferredListenableBuilder> {
  bool _rebuildQueued = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_handleChange);
  }

  @override
  void didUpdateWidget(DeferredListenableBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_handleChange);
      widget.listenable.addListener(_handleChange);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handleChange);
    super.dispose();
  }

  void _handleChange() {
    if (!_isBuilding) {
      setState(() {});
      return;
    }
    if (_rebuildQueued) return;
    _rebuildQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildQueued = false;
      if (mounted) setState(() {});
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  bool get _isBuilding =>
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks ||
      ((context as Element).owner?.debugBuilding ?? false);

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.child);
}
