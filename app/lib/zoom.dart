import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'binder.dart';
import 'watch.dart';

/// アプリ全体の拡大と縮小（FR-0113）。Ctrl＋ホイール、Ctrl＋「＋」、Ctrl＋「－」、Ctrl＋0。
class Zoom extends StatefulWidget {
  const Zoom({super.key, required this.binder, required this.child});

  final Binder binder;
  final Widget child;

  @override
  State<Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<Zoom> {
  /// 日本語のキーボードでは「;」、英語のキーボードでは「=」のキーに「＋」がある。
  static final _steps = {
    LogicalKeyboardKey.add: 1,
    LogicalKeyboardKey.semicolon: 1,
    LogicalKeyboardKey.equal: 1,
    LogicalKeyboardKey.numpadAdd: 1,
    LogicalKeyboardKey.minus: -1,
    LogicalKeyboardKey.numpadSubtract: -1,
    LogicalKeyboardKey.digit0: 0,
    LogicalKeyboardKey.numpad0: 0,
  };

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final step = _steps[event.logicalKey];
    if (step == null || event is KeyUpEvent || !keyboard.isControlPressed || keyboard.isAltPressed) {
      return false;
    }
    widget.binder.zoomStep(step);
    return true;
  }

  @override
  Widget build(BuildContext context) => CtrlWheel(
    onStep: (step, _) => widget.binder.zoomStep(step),
    child: Watch(
      on: widget.binder.zoom,
      read: () => widget.binder.zoom.value / 100,
      builder: (context, scale) {
        final window = MediaQuery.of(context);
        return MediaQuery(
          data: window.copyWith(size: window.size / scale, devicePixelRatio: window.devicePixelRatio * scale),
          child: Scaled(scale: scale, child: widget.child),
        );
      },
    ),
  );
}

/// 文字列を選べるところで使うスクロール。[builder] には今の拡大の倍率を渡すので、動かす中身を Scaled で包む。
///
/// Flutterは、拡大して描いている中では、スクロールした量を倍率なしで数える。そのままでは、スクロールした後に
/// なぞると、選ばれるところがずれる（DSN-0127）。スクロールは拡大しない大きさで行い、中身だけを拡大する。
class PlainScroll extends StatelessWidget {
  const PlainScroll({super.key, required this.builder});

  final Widget Function(double zoom) builder;

  @override
  Widget build(BuildContext context) {
    final zoom = MediaQuery.devicePixelRatioOf(context) / View.of(context).devicePixelRatio;
    return Scaled(scale: 1 / zoom, child: builder(zoom));
  }
}

/// 中身を、倍率の分だけ狭い場所に並べてから、広げて描く。1より小さければ、その逆。
class Scaled extends SingleChildRenderObjectWidget {
  const Scaled({super.key, required this.scale, required Widget super.child});

  final double scale;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderScaled(scale);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderScaled).scale = scale;
}

class _RenderScaled extends RenderProxyBox {
  _RenderScaled(this._scale);

  double _scale;
  set scale(double value) {
    if (value != _scale) {
      _scale = value;
      markNeedsLayout();
    }
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  double computeMinIntrinsicWidth(double height) => super.computeMinIntrinsicWidth(height / _scale) * _scale;

  @override
  double computeMaxIntrinsicWidth(double height) => super.computeMaxIntrinsicWidth(height / _scale) * _scale;

  @override
  double computeMinIntrinsicHeight(double width) => super.computeMinIntrinsicHeight(width / _scale) * _scale;

  @override
  double computeMaxIntrinsicHeight(double width) => super.computeMaxIntrinsicHeight(width / _scale) * _scale;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child!.getDryLayout(constraints / _scale) * _scale);

  @override
  void performLayout() {
    child!.layout(constraints / _scale, parentUsesSize: true);
    size = constraints.constrain(child!.size * _scale);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => result.addWithPaintTransform(
    transform: _transform,
    position: position,
    hitTest: (result, position) => super.hitTestChildren(result, position: position),
  );

  @override
  void paint(PaintingContext context, Offset offset) => layer = context.pushTransform(
    needsCompositing,
    offset,
    _transform,
    super.paint,
    oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
  );

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.multiply(_transform);
}

/// Ctrl＋ホイールを、1段階の拡大（1）か縮小（-1）として渡す。
/// 重なっているときは、内側だけが受け取る。拡大した画像の上では、アプリ全体の大きさは変えない。
class CtrlWheel extends StatelessWidget {
  const CtrlWheel({super.key, required this.onStep, required this.child});

  final void Function(int step, Offset at) onStep;
  final Widget child;

  /// 一覧などのスクロール。Ctrlを押している間は、縦のホイールでは動かさない。
  static final scroll = const MaterialScrollBehavior().copyWith(
    pointerAxisModifiers: {
      ...const MaterialScrollBehavior().pointerAxisModifiers,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlRight,
    },
  );

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is PointerScrollEvent && event.scrollDelta.dy != 0 && HardwareKeyboard.instance.isControlPressed) {
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => onStep(event.scrollDelta.dy < 0 ? 1 : -1, event.localPosition),
        );
      }
    },
    child: child,
  );
}
