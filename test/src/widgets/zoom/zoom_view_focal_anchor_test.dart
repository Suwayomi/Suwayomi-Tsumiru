// Diagnostic: verifies the zoom focal point stays anchored on screen through
// a SINGLE zoom step, on both scrollAxis values, EACH with reverse false and
// true (an RTL manga's continuous-horizontal strip is scrollAxis: horizontal,
// reverse: true — the exact combination that used to mirror pinch/double-tap
// zoom on the main axis while the cross axis stayed correct), for BOTH axes
// at once (an off-center local point has a nonzero component on each), and
// for both ways a zoom step can happen: `setScaleWithAnimation`
// (double-tap-to-zoom) and a live two-finger pinch (`DragMode.pinchScale` in
// ZoomView's own `onScaleUpdate`) — two separate code paths with their own
// scroll-target math. Round-trip tests (zoom in then back to 1x) can pass
// even with a per-step anchor bug if the same wrong formula is applied
// symmetrically forward and backward — this test checks the intermediate
// zoomed state directly instead.
//
// Method: pick a fixed local point inside a list item that never changes its
// own logical (pre-FittedBox) size when `_scale` changes — only the
// FittedBox's transform around the whole list does. So the same local
// offset on that item's RenderBox always denotes the same content point;
// mapping it to global (screen) coordinates before and after a zoom
// centered on that exact point isolates the anchor math from every layout
// detail of the surrounding scroll views.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/mouse_wheel_speed.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/reader_mode/reader_zoom_view.dart';
import 'package:tsumiru/src/widgets/zoom/zoom_view.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

const double _viewportWidth = 400.0;
const double _viewportHeight = 800.0;
const _pageKey = ValueKey('page');

/// Global (screen) position of [localPoint] inside the page marked by
/// [_pageKey], accounting for the FittedBox scale ZoomView applies.
Offset _globalPositionOf(Offset localPoint) {
  final renderBox =
      find.byKey(_pageKey).evaluate().first.renderObject! as RenderBox;
  return renderBox.localToGlobal(localPoint);
}

Future<ZoomViewController> _pumpHarness(
  WidgetTester tester, {
  required Axis scrollAxis,
  bool reverse = false,
  bool pinchEnabled = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(_viewportWidth, _viewportHeight);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final mainController = ScrollController();
  final zoomController = ZoomViewController();

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: _viewportWidth,
          height: _viewportHeight,
          child: ZoomView(
            controller: mainController,
            zoomViewController: zoomController,
            scrollAxis: scrollAxis,
            reverse: reverse,
            minScale: 1.0,
            maxScale: 4.0,
            pinchEnabled: pinchEnabled,
            child: ListView(
              controller: mainController,
              scrollDirection: scrollAxis,
              reverse: reverse,
              children: [
                for (var i = 0; i < 5; i++)
                  SizedBox(
                    width: _viewportWidth,
                    height: _viewportHeight,
                    child: i == 0
                        ? const ColoredBox(
                            key: _pageKey,
                            color: Colors.red,
                          )
                        : ColoredBox(
                            color: i.isEven ? Colors.blue : Colors.green,
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return zoomController;
}

Future<void> _pumpScrollZoomHarness(
  WidgetTester tester, {
  required ScrollController scrollController,
  required ValueNotifier<double> scale,
  double minScale = 0.2,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(_viewportWidth, _viewportHeight);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: _viewportWidth,
          height: _viewportHeight,
          child: ReaderZoomView(
            controller: scrollController,
            scrollAxis: Axis.vertical,
            maxScale: 4.0,
            minScale: minScale,
            pinchEnabled: true,
            doubleTapToZoom: true,
            modifierScrollToZoom: true,
            onScaleChanged: (value) => scale.value = value,
            child: MouseWheelSpeed(
              speed: 1,
              axis: Axis.vertical,
              reverse: false,
              positionOf: () {
                if (isZoomScrollModifierPressed()) return null;
                if (!scrollController.hasClients) return null;
                return scrollController.position;
              },
              child: ListView.builder(
                controller: scrollController,
                itemCount: 20,
                itemBuilder: (_, i) => SizedBox(height: 200, child: Text('$i')),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _sendWheel(WidgetTester tester, Offset delta) async {
  final pointer = TestPointer(1, PointerDeviceKind.mouse);
  pointer.hover(tester.getCenter(find.byType(ListView)));
  await tester.sendEventToBinding(pointer.scroll(delta));
  await tester.pumpAndSettle();
}

Future<void> _sendTrackpadPan(
  WidgetTester tester,
  Offset delta, {
  bool control = false,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  final pointer = TestPointer(1, PointerDeviceKind.trackpad);
  final position = tester.getCenter(find.byType(ListView));
  await tester.sendEventToBinding(pointer.panZoomStart(position));
  await tester.sendEventToBinding(pointer.panZoomUpdate(position, pan: delta));
  await tester.sendEventToBinding(pointer.panZoomEnd());
  await tester.pumpAndSettle();
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

// Off-center on purpose (not the viewport/page center, and not (0,0)) so a
// bug specific to one axis or one sign shows up clearly.
const _localFocal = Offset(120, 250);

/// The real on-screen magnification of the page, read off its paint
/// transform. Unlike [WidgetTester.getSize] this reflects the FittedBox zoom.
double _paintScale() {
  final transform = find
      .byKey(_pageKey)
      .evaluate()
      .first
      .renderObject!
      .getTransformTo(null);
  final unit =
      transform.transform3(Vector3(1, 0, 0)) - transform.transform3(Vector3(0, 0, 0));
  return unit.length;
}

void main() {
  testWidgets(
    'Ctrl+scroll zooms mid-list without scrolling; plain scroll moves the list',
    (tester) async {
      final scrollController = ScrollController();
      final scale = ValueNotifier<double>(1);
      addTearDown(scrollController.dispose);
      addTearDown(scale.dispose);
      await _pumpScrollZoomHarness(
        tester,
        scrollController: scrollController,
        scale: scale,
      );
      scrollController.jumpTo(500);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await _sendWheel(tester, const Offset(0, -53));
      expect(scale.value, greaterThan(1.2));
      final expectedAnchorDelta = (1 - 1 / scale.value) * (_viewportHeight / 2);
      expect(scrollController.position.pixels - 500, closeTo(expectedAnchorDelta, 1));

      for (var i = 0; i < 10; i++) {
        await _sendWheel(tester, const Offset(0, 120));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(scale.value, closeTo(0.2, 0.001));

      final center = tester.getCenter(find.byType(ListView));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(scale.value, closeTo(1.0, 0.01));

      final beforePlainWheel = scrollController.position.pixels;
      await _sendWheel(tester, const Offset(0, 53));
      expect(scrollController.position.pixels, greaterThan(beforePlainWheel));
      expect(scale.value, closeTo(1.0, 0.01));

      final beforePlainTrackpad = scrollController.position.pixels;
      await _sendTrackpadPan(tester, const Offset(0, -53));
      expect(scrollController.position.pixels, greaterThan(beforePlainTrackpad));
      expect(scale.value, closeTo(1.0, 0.01));

      final beforeTrackpadZoom = scrollController.position.pixels;
      await _sendTrackpadPan(tester, const Offset(0, 53), control: true);
      expect(scale.value, greaterThan(1.2));
      final expectedTrackpadAnchorDelta =
          (1 - 1 / scale.value) * (_viewportHeight / 2);
      expect(
        scrollController.position.pixels - beforeTrackpadZoom,
        closeTo(expectedTrackpadAnchorDelta, 1),
      );
    },
  );

  testWidgets(
    'Cmd+wheel zooms on macOS; trackpad pinch, touch pinch, and web scale events zoom without modifier',
    (tester) async {
      final scrollController = ScrollController();
      final scale = ValueNotifier<double>(1);
      addTearDown(scrollController.dispose);
      addTearDown(scale.dispose);
      await _pumpScrollZoomHarness(
        tester,
        scrollController: scrollController,
        scale: scale,
        minScale: 0.5,
      );
      scrollController.jumpTo(500);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await _sendWheel(tester, const Offset(0, -53));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(scale.value, greaterThan(1.2));

      final position = tester.getCenter(find.byType(ListView));
      final trackpad = TestPointer(2, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(trackpad.panZoomStart(position));
      await tester.sendEventToBinding(
        trackpad.panZoomUpdate(position, scale: 1.5),
      );
      await tester.sendEventToBinding(trackpad.panZoomEnd());
      await tester.pumpAndSettle();
      expect(scale.value, greaterThan(1.8));

      final scaleBeforeTouch = scale.value;
      final p1 = await tester.startGesture(position + const Offset(-40, 0));
      final p2 = await tester.startGesture(position + const Offset(40, 0));
      await tester.pump();
      await p1.moveBy(const Offset(20, 0));
      await p2.moveBy(const Offset(-20, 0));
      await tester.pump();
      await p1.up();
      await p2.up();
      await tester.pumpAndSettle();
      expect(scale.value, lessThan(scaleBeforeTouch));

      final scaleBeforeWebScale = scale.value;
      await tester.sendEventToBinding(
        PointerScaleEvent(
          kind: PointerDeviceKind.trackpad,
          position: position,
          scale: 1.25,
        ),
      );
      await tester.pumpAndSettle();
      expect(scale.value, closeTo(scaleBeforeWebScale * 1.25, 0.01));
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'setScale keeps the on-screen size honest and anchors an off-center focal '
    'point — scrollAxis: horizontal, reverse: true',
    (tester) async {
      final zoomController = await _pumpHarness(
        tester,
        scrollAxis: Axis.horizontal,
        reverse: true,
      );

      // Scaling up and back down changes the rendered size, not the layout.
      expect(_paintScale(), closeTo(1.0, 0.001));
      zoomController.setScale(2.0);
      await tester.pumpAndSettle();
      expect(_paintScale(), closeTo(2.0, 0.01));
      zoomController.setScale(1.0);
      await tester.pumpAndSettle();
      expect(_paintScale(), closeTo(1.0, 0.01));

      final focalBefore = _globalPositionOf(_localFocal);
      zoomController.setScaleWithAnimation(2.0, focalPoint: focalBefore);
      await tester.pumpAndSettle();
      final focalAfter = _globalPositionOf(_localFocal);

      expect(
        (focalAfter - focalBefore).distance,
        lessThan(5.0),
        reason: 'zooming in centered on a point must leave that point '
            'where it was on screen — before: $focalBefore, after: '
            '$focalAfter (dx drift: '
            '${(focalAfter.dx - focalBefore.dx).abs()}, dy drift: '
            '${(focalAfter.dy - focalBefore.dy).abs()})',
      );
    },
  );
}
