import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/widgets/zoomable_visual_aid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List bytes;
  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 400, 200), Paint()..color = Colors.blue);
    final picture = recorder.endRecording();
    final image = await picture.toImage(400, 200);
    bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
  });

  Future<void> showGallery(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(MaterialApp(home: _Gallery(image: MemoryImage(bytes))));
    await tester.pumpAndSettle();
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  TransformationController controller(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
      .transformationController!;

  Future<void> doubleTap(WidgetTester tester, Offset point) async {
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
  }

  testWidgets('double tap zooms smoothly around the tap and restores fit',
      (tester) async {
    await showGallery(tester);
    await doubleTap(tester, const Offset(80, 270));
    final transform = controller(tester);
    expect(transform.value.getMaxScaleOnAxis(), closeTo(3, .01));
    expect(transform.value.storage[12], closeTo(-160, .1));
    expect(find.text('Locked'), findsOneWidget);
    // Landscape image remains centred vertically when it is shorter than the viewport.
    expect(transform.value.storage[13], closeTo(-600, .1));
    await doubleTap(tester, const Offset(140, 320));
    expect(transform.value, Matrix4.identity());
    expect(find.text('Ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('swipe changes images at fit, panning stays on the zoomed image',
      (tester) async {
    await showGallery(tester);
    await tester.dragFrom(const Offset(300, 300), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    await doubleTap(tester, const Offset(180, 300));
    final beforePan = controller(tester).value.storage[12];
    await tester.dragFrom(const Offset(220, 300), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    expect(controller(tester).value.getMaxScaleOnAxis(), greaterThan(1));
    expect(controller(tester).value.storage[12], lessThan(beforePan));
    // Arrow navigation from a zoomed image must not lock the next image.
    await tester.tap(find.byTooltip('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Page 3'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(controller(tester).value, Matrix4.identity());
    expect(tester.takeException(), isNull);
  });

  testWidgets('two-finger pinch zooms without switching pages', (tester) async {
    await showGallery(tester);
    final left = await tester.startGesture(const Offset(140, 300), pointer: 1);
    final right = await tester.startGesture(const Offset(220, 300), pointer: 2);
    await tester.pump();
    await left.moveTo(const Offset(100, 300));
    await right.moveTo(const Offset(260, 300));
    await tester.pump();
    await left.moveTo(const Offset(60, 300));
    await right.moveTo(const Offset(300, 300));
    await tester.pump();
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(controller(tester).value.getMaxScaleOnAxis(), greaterThan(1.1));
    expect(find.text('Page 1'), findsOneWidget);
    final pinchLeft =
        await tester.startGesture(const Offset(50, 300), pointer: 3);
    final pinchRight =
        await tester.startGesture(const Offset(310, 300), pointer: 4);
    await tester.pump();
    await pinchLeft.moveTo(const Offset(130, 300));
    await pinchRight.moveTo(const Offset(230, 300));
    await tester.pump();
    await pinchLeft.moveTo(const Offset(175, 300));
    await pinchRight.moveTo(const Offset(185, 300));
    await tester.pump();
    await pinchLeft.up();
    await pinchRight.up();
    await tester.pumpAndSettle();
    expect(controller(tester).value, Matrix4.identity());
    expect(find.text('Ready'), findsOneWidget);
    await tester.dragFrom(const Offset(300, 300), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Gallery extends StatefulWidget {
  final ImageProvider image;
  const _Gallery({required this.image});
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  final pages = PageController();
  int current = 0;
  bool locked = false;
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
          body: Stack(children: [
        PageView.builder(
          controller: pages,
          physics: locked
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          itemCount: 3,
          onPageChanged: (i) => setState(() {
            current = i;
            locked = false;
          }),
          itemBuilder: (_, i) => ZoomableVisualAid(
            imageProvider: widget.image,
            active: i == current,
            onZoomChanged: (value) {
              if (i == current) setState(() => locked = value);
            },
          ),
        ),
        Positioned(top: 0, left: 0, child: Text('Page ${current + 1}')),
        Positioned(top: 0, left: 100, child: Text(locked ? 'Locked' : 'Ready')),
        Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Next',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => pages.nextPage(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut),
            )),
      ]));
}
