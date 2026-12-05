import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Photo-style zoom shared by product and doctor galleries.
class ZoomableVisualAid extends StatefulWidget {
  final ImageProvider imageProvider;
  final bool active;
  final ValueChanged<bool> onZoomChanged;

  const ZoomableVisualAid({
    super.key,
    required this.imageProvider,
    required this.onZoomChanged,
    this.active = true,
  });

  @override
  State<ZoomableVisualAid> createState() => _ZoomableVisualAidState();
}

class _ZoomableVisualAidState extends State<ZoomableVisualAid>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _animation;
  Animation<Matrix4>? _tween;
  ImageStream? _stream;
  late final ImageStreamListener _imageListener;
  Size? _imageSize;
  Size _viewport = Size.zero;
  Offset _tap = Offset.zero;
  final _pointers = <int>{};
  bool _locked = false;
  bool _adjusting = false;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        if (_tween != null) _transform.value = _bounded(_tween!.value);
      });
    _transform.addListener(_changed);
    _imageListener = ImageStreamListener((info, _) {
      if (!mounted) return;
      setState(() => _imageSize = Size(
            info.image.width.toDouble(),
            info.image.height.toDouble(),
          ));
      info.dispose();
    }, onError: (_, __) {
      // Image.errorBuilder displays the failure without disabling gallery navigation.
    });
  }

  void _resolveImage() {
    _stream?.removeListener(_imageListener);
    _stream =
        widget.imageProvider.resolve(createLocalImageConfiguration(context));
    _stream!.addListener(_imageListener);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant ZoomableVisualAid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageProvider != widget.imageProvider) {
      _imageSize = null;
      _resolveImage();
    }
    if (oldWidget.active != widget.active ||
        oldWidget.imageProvider != widget.imageProvider) {
      _animation.stop();
      // Defer notification until the gallery has finished changing its page.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _pointers.clear();
        _transform.value = Matrix4.identity();
        _notify();
      });
    }
  }

  void _notify() {
    final locked = widget.active &&
        (_pointers.length > 1 || _transform.value.getMaxScaleOnAxis() > 1.01);
    if (locked == _locked) return;
    _locked = locked;
    widget.onZoomChanged(locked);
  }

  Matrix4 _bounded(Matrix4 matrix) {
    final image = _imageSize;
    if (image == null || _viewport.isEmpty) return matrix;
    final scale = matrix.getMaxScaleOnAxis().clamp(1.0, 6.0).toDouble();
    final fit = math.min(
        _viewport.width / image.width, _viewport.height / image.height);
    double axis(double viewport, double content, double translation) {
      final margin = (viewport - content) / 2;
      if (content * scale <= viewport) return viewport * (1 - scale) / 2;
      return translation
          .clamp(viewport - (margin + content) * scale, -margin * scale)
          .toDouble();
    }

    return Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        axis(_viewport.width, image.width * fit, matrix.storage[12]),
        axis(_viewport.height, image.height * fit, matrix.storage[13]),
        0,
      );
  }

  void _changed() {
    if (_adjusting) return;
    _adjusting = true;
    final bounded = _bounded(_transform.value);
    if (bounded != _transform.value) _transform.value = bounded;
    _adjusting = false;
    _notify();
  }

  void _animateTo(Matrix4 target) {
    _animation.stop();
    _tween = Matrix4Tween(begin: _transform.value.clone(), end: target).animate(
      CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic),
    );
    _animation.forward(from: 0);
  }

  void _doubleTap() {
    if (_imageSize == null) return;
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _animateTo(Matrix4.identity());
    } else {
      _animateTo(_bounded(Matrix4.diagonal3Values(3, 3, 1)
        ..setTranslationRaw(-2 * _tap.dx, -2 * _tap.dy, 0)));
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_imageListener);
    _animation.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        if (_viewport != size) {
          _viewport = size;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _animation.stop();
              _transform.value = Matrix4.identity();
            }
          });
        }
        // This detector stays outside the transform: double-tap coordinates are
        // always viewport coordinates, including after panning or a previous zoom.
        return Listener(
          onPointerDown: (event) {
            _animation.stop();
            _pointers.add(event.pointer);
            _notify();
          },
          onPointerUp: (event) {
            _pointers.remove(event.pointer);
            _notify();
          },
          onPointerCancel: (event) {
            _pointers.remove(event.pointer);
            _notify();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTapDown: (details) => _tap = details.localPosition,
            onDoubleTap: _doubleTap,
            child: InteractiveViewer(
              transformationController: _transform,
              minScale: 1,
              maxScale: 6,
              trackpadScrollCausesScale: true,
              onInteractionStart: (_) => _animation.stop(),
              onInteractionEnd: (_) {
                if (_transform.value.getMaxScaleOnAxis() < 1.05) {
                  _animateTo(Matrix4.identity());
                }
                _notify();
              },
              child: SizedBox.expand(
                  child: Image(
                image: widget.imageProvider,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : const Center(
                        child: CircularProgressIndicator(color: Colors.white)),
                errorBuilder: (_, __, ___) => const Center(
                    child: Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54,
                  size: 64,
                )),
              )),
            ),
          ),
        );
      });
}
