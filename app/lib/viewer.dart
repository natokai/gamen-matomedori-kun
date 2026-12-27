import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'watch.dart';
import 'widgets.dart';
import 'zoom.dart';

/// 1枚を大きく見る。見たまま、前後に移れる（FR-0061）。
/// 戻る操作は左上に、拡大と移動の操作は画像の下に置き、画像に重ねない。
class PictureViewer extends StatefulWidget {
  const PictureViewer({
    super.key,
    required this.path,
    required this.title,
    required this.index,
    required this.count,
    required this.onIndex,
    required this.onClose,
    required this.text,
    this.actions,
    this.message,
  });

  final String path;
  final String title;
  final int index;
  final int count;
  final ValueChanged<int> onIndex;
  final VoidCallback onClose;

  /// 題名の横に加える操作。
  final Widget? actions;

  /// 題名の下に出す知らせ。
  final Widget? message;

  /// 画像の横に出す、読み取った文字。
  final Widget text;

  @override
  State<PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends State<PictureViewer> {
  static const _scales = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0];

  /// 全体が収まる大きさ。
  static const _standard = 3;

  final _transform = TransformationController();
  final _step = ValueNotifier(_standard);
  final _back = FocusNode();
  Size _area = Size.zero;

  @override
  void initState() {
    super.initState();
    // 前に操作していたサイドバーなどに戻らず、開いてすぐ、キーで移れるように
    WidgetsBinding.instance.addPostFrameCallback((_) => _back.requestFocus());
  }

  @override
  void dispose() {
    _back.dispose();
    _transform.dispose();
    _step.dispose();
    super.dispose();
  }

  /// [at] にあるものを、動かさずに大きさを変える。なければ、真ん中を基準にする。
  void _zoom(int step, [Offset? at]) {
    final next = step.clamp(0, _scales.length - 1);
    final scale = _scales[next];
    final center = at ?? _area.center(Offset.zero);
    final moved = center - _transform.toScene(center) * scale;
    _step.value = next;
    _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(_within(moved.dx, _area.width, scale), _within(moved.dy, _area.height, scale), 0);
  }

  /// 小さいときは真ん中に置き、大きいときは端に隙間を作らない。
  double _within(double shift, double length, double scale) {
    final room = length * (1 - scale);
    return scale <= 1 ? room / 2 : shift.clamp(room, 0);
  }

  void _resized(Size area) {
    if (area != _area) {
      _area = area;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _zoom(_step.value);
        }
      });
    }
  }

  void _go(int next) {
    if (next >= 0 && next < widget.count && next != widget.index) {
      widget.onIndex(next);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(widget.index + 1),
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(widget.index - 1),
      const SingleActivator(LogicalKeyboardKey.home): () => _go(0),
      const SingleActivator(LogicalKeyboardKey.end): () => _go(widget.count - 1),
      const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      const CharacterActivator('+'): () => _zoom(_step.value + 1),
      const CharacterActivator('-'): () => _zoom(_step.value - 1),
      const CharacterActivator('0'): () => _zoom(_standard),
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CopyArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                GoBack(focusNode: _back, onPressed: widget.onClose),
                Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
                ?widget.actions,
              ],
            ),
          ),
        ),
        ?widget.message,
        Expanded(
          child: LayoutBuilder(
            builder: (context, area) {
              // 文字を大きくしていて狭いときは、下に出す
              final side = 280 * scaleOf(context);
              final beside = area.maxWidth > side * 2.5;
              return Flex(
                direction: beside ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _pane()),
                  if (beside) const VerticalDivider(width: 1) else const Divider(height: 1),
                  SizedBox(
                    width: beside ? side : null,
                    height: beside ? null : area.maxHeight * 0.4,
                    child: widget.text,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _navigation() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _move(Icons.skip_previous, '最初の画像', 0),
      _move(Icons.arrow_left, '前の画像', widget.index - 1, size: 40),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Semantics(
          liveRegion: true,
          child: Text('${widget.index + 1}／${widget.count}', semanticsLabel: '${widget.count}枚中${widget.index + 1}枚目'),
        ),
      ),
      _move(Icons.arrow_right, '次の画像', widget.index + 1, size: 40),
      _move(Icons.skip_next, '最後の画像', widget.count - 1),
    ],
  );

  Widget _move(IconData icon, String label, int target, {double size = 28}) => IconButton(
    icon: Icon(icon, size: size),
    padding: EdgeInsets.zero,
    tooltip: label,
    onPressed: target >= 0 && target < widget.count && target != widget.index ? () => _go(target) : null,
  );

  /// 画像と、その下の操作。
  Widget _pane() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (_, constraints) {
            _resized(constraints.biggest);
            return CtrlWheel(onStep: (step, at) => _zoom(_step.value + step, at), child: _picture());
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 32,
          children: [_zoomButtons(), _navigation()],
        ),
      ),
    ],
  );

  Widget _picture() => Watch(
    on: _step,
    read: () => _step.value > _standard,
    builder: (_, large) => InteractiveViewer(
      transformationController: _transform,
      minScale: _scales.first,
      maxScale: _scales.last,
      scaleEnabled: false,
      panEnabled: large,
      child: Center(
        child: Image.file(
          File(widget.path),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          semanticLabel: widget.title,
          errorBuilder: (_, _, _) => const Text('画像を読み込めません'),
        ),
      ),
    ),
  );

  Widget _zoomButtons() => Watch(
    on: _step,
    read: () => _step.value,
    builder: (_, step) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(icon: const Icon(Icons.zoom_out), tooltip: '縮小', onPressed: step > 0 ? () => _zoom(step - 1) : null),
        IconButton(icon: const Icon(Icons.youtube_searched_for), tooltip: '標準', onPressed: () => _zoom(_standard)),
        IconButton(
          icon: const Icon(Icons.zoom_in),
          tooltip: '拡大',
          onPressed: step < _scales.length - 1 ? () => _zoom(step + 1) : null,
        ),
      ],
    ),
  );
}
