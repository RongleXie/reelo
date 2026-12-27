import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/models.dart';

class CoverLightChanged extends Notification {
  const CoverLightChanged(this.color);
  final Color color;
}

/// Reuses the same image stream as the poster. Only a thumbnail is read back.
class CoverLight extends StatefulWidget {
  const CoverLight({
    super.key,
    required this.work,
    required this.builder,
    this.initialTint,
    this.syncDock = false,
  });

  final Work work;
  final Widget Function(BuildContext context, Color tint) builder;
  final Color? initialTint;
  final bool syncDock;

  @override
  State<CoverLight> createState() => _CoverLightState();
}

class _CoverLightState extends State<CoverLight> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_sample, onError: _unavailable);
  late Color _tint;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(CoverLight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work != widget.work ||
        oldWidget.syncDock != widget.syncDock) {
      _resolve();
    }
  }

  void _resolve() {
    final work = widget.work;
    final asset = work.posterAsset;
    final url = work.posterUrl;
    ImageProvider? image;
    if (asset != null) {
      image = AssetImage(asset);
    } else if (url != null && url.isNotEmpty) {
      image = NetworkImage(url);
    }
    final stream = image?.resolve(createLocalImageConfiguration(context));
    if (stream != null && _stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream;
    _request++;
    _tint = Color(work.accentColor);
    _publish();
    stream?.addListener(_listener);
  }

  void _publish() {
    if (!widget.syncDock) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.syncDock) {
        CoverLightChanged(_tint).dispatch(context);
      }
    });
  }

  void _unavailable(Object error, StackTrace? trace) {
    // The foreground poster handles its own missing-image state.
    _stream?.removeListener(_listener);
  }

  Future<void> _sample(ImageInfo info, bool synchronousCall) async {
    final request = _request;
    _stream?.removeListener(_listener);
    try {
      final image = info.image;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        const Rect.fromLTWH(0, 0, 16, 24),
        Paint()..filterQuality = FilterQuality.low,
      );
      final picture = recorder.endRecording();
      final ui.Image sample;
      try {
        sample = await picture.toImage(16, 24);
      } finally {
        picture.dispose();
      }
      try {
        final bytes = await sample.toByteData();
        if (!mounted || request != _request || bytes == null) return;
        final color = _coverHue(bytes);
        if (color == null || color == _tint) return;
        setState(() => _tint = color);
        _publish();
      } finally {
        sample.dispose();
      }
    } on Exception {
      // Some renderers cannot read back image pixels. Keep the catalog accent.
    } finally {
      info.dispose();
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Color?>(
    // A tap during a swipe can carry a partially blended color. Use it only
    // for the first frame so an unavailable cover settles on its own accent.
    tween: ColorTween(begin: widget.initialTint, end: _tint),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 340),
    builder: (context, color, _) => widget.builder(context, color ?? _tint),
  );
}

// Favor the strongest family of midtones over borders, white type and shadows.
Color? _coverHue(ByteData pixels) {
  final weights = List<double>.filled(24, 0);
  var peak = 0;
  for (var i = 0; i < pixels.lengthInBytes; i += 4) {
    if (pixels.getUint8(i + 3) < 220) continue;
    final color = HSLColor.fromColor(
      Color.fromARGB(
        255,
        pixels.getUint8(i),
        pixels.getUint8(i + 1),
        pixels.getUint8(i + 2),
      ),
    );
    if (color.lightness < .12 ||
        color.lightness > .88 ||
        color.saturation < .08) {
      continue;
    }
    final index = (color.hue / 15).round() % weights.length;
    weights[index] += color.saturation * (1 - (color.lightness - .5).abs());
    if (weights[index] > weights[peak]) peak = index;
  }
  return weights[peak] == 0
      ? null
      : HSLColor.fromAHSL(1, peak * 15.0, .68, .62).toColor();
}
