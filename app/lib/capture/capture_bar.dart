import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme.dart';
import '../watch.dart';
import '../widgets.dart';
import 'capture_model.dart';
import 'notice_box.dart';

/// 操作バー。範囲を選んでから撮り始めるまでと、撮影中は、この小さな窓だけを手前に出す（FR-0127）。
class CaptureBar extends StatelessWidget {
  const CaptureBar({super.key, required this.model});

  final CaptureModel model;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerUp: (_) => model.touched(),
    child: Scaffold(
      body: SingleChildScrollView(child: _Content(model: model)),
    ),
  );
}

/// 操作バーに変える前に、中身の高さだけを測る。中身は出さない。
class BarRuler extends StatelessWidget {
  const BarRuler({super.key, required this.model});

  final CaptureModel model;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Offstage(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: barWidth,
        maxWidth: barWidth,
        minHeight: 0,
        maxHeight: double.infinity,
        child: ExcludeFocus(child: _Content(model: model)),
      ),
    ),
  );
}

/// 操作バーの中身。高さが変わるたびに、窓を合わせる。
class _Content extends StatelessWidget {
  const _Content({required this.model});

  final CaptureModel model;

  @override
  Widget build(BuildContext context) => _ReportHeight(
    onHeight: model.fitBar,
    child: CopyArea(
      // 知らせの文でボタンが動かないよう、文はボタンより下に置く
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _controls(),
            NoticeBox(model: model),
          ],
        ),
      ),
    ),
  );

  Widget _controls() => Watch(
    on: model,
    read: () => model.phase,
    builder: (context, phase) {
      final capturing = model.isCapturing;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (capturing) _LastPage(model: model),
          Watch(
            on: model,
            read: () => (model.statusText ?? '', model.isCountingDown),
            builder: (context, shown) {
              final (text, countingDown) = shown;
              final theme = Theme.of(context);
              return ConstrainedBox(
                // 最後の1枚が出る前から、同じ高さにしておく。撮り始めたときに、窓の大きさを変えないため
                constraints: const BoxConstraints(minHeight: _lastPageHeight),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      text,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: countingDown ? warningRed(theme.brightness) : null,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          ...switch (phase) {
            Phase.idle || Phase.chosen => [
              _button('START', model.countDown, allowed: phase == Phase.chosen, filled: true),
              _button('撮影範囲を変更', model.chooseRegion, allowed: phase == Phase.chosen),
            ],
            _ => [
              _button('今すぐ撮影', model.snap, allowed: capturing, filled: true),
              ?switch (phase) {
                Phase.paused => _button('再開', model.resume),
                Phase.counting || Phase.capturing when !model.automatic => null, // 押したときだけ撮るので、止めるものがない
                _ => _button('一時停止', model.pause, allowed: capturing),
              },
              _button('完了', model.finish, allowed: capturing),
            ],
          },
        ],
      );
    },
  );

  // 名前ごとに別のボタンとする。「START」が「今すぐ撮影」に替わっても、操作の対象や押している状態を引き継がない
  Widget _button(String label, VoidCallback action, {bool allowed = true, bool filled = false}) => ActButton(
    label,
    key: ValueKey(label),
    on: model,
    enabled: () => allowed && !model.working,
    onPressed: action,
    filled: filled,
  );
}

const _lastPageHeight = 54.0;

/// 最後に撮った1枚（FR-0022）。
class _LastPage extends StatelessWidget {
  const _LastPage({required this.model});

  final CaptureModel model;

  @override
  Widget build(BuildContext context) => Container(
    width: 96,
    height: _lastPageHeight,
    decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outline)),
    child: Watch(
      on: model,
      read: () => (model.session, model.lastPage),
      builder: (_, last) => switch (last) {
        (final String session, final int page) => Image.file(
          File(model.binder.thumbnailPath(session, page)),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: '直近の撮影画像、${model.count}枚目',
          errorBuilder: (_, _, _) => const Center(child: Text('—')),
        ),
        _ => const SizedBox(),
      },
    ),
  );
}

class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.onHeight = onHeight;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _told;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height != _told) {
      _told = height;
      WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
    }
  }
}
