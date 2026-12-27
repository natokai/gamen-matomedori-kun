import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine_client.dart';
import '../focus.dart';
import '../watch.dart';
import '../widgets.dart';
import 'capture_model.dart';
import 'notice_box.dart';

/// 大きな窓の「撮影」の画面。撮り方を決めて、撮影を始める。
class CaptureView extends StatelessWidget {
  const CaptureView({super.key, required this.model});

  final CaptureModel model;

  static const _sensitivities = {'low': '低（大きな変化のみ）', 'standard': '標準', 'high': '高（小さな変化も検出）'};
  static const _directions = {'right': '右（→）', 'left': '左（←）', 'up': '上（↑）', 'down': '下（↓）'};

  @override
  Widget build(BuildContext context) => ScrollPage(
    title: '撮影',
    children: [
      _begin(),
      NoticeBox(model: model),
      const SizedBox(height: 24),
      // 保存してある設定が届いてから出す
      Watch(
        on: model.binder.status,
        read: () => model.binder.status.value == EngineStatus.ready,
        builder: (_, ready) => ready ? Panel(title: '撮影設定', child: _options()) : const SizedBox(),
      ),
    ],
  );

  Widget _begin() => Wrap(
    spacing: 16,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      ActButton(
        'START',
        on: model,
        enabled: () => model.phase == Phase.idle && !model.working,
        onPressed: model.chooseRegion,
        filled: true,
      ),
      Watch(
        on: model,
        read: () => model.statusText,
        builder: (_, text) => text == null
            ? const Text('撮影範囲を指定し、操作バーの「START」を押すと、$countdown秒後に撮影を開始します。')
            : Semantics(liveRegion: true, child: Text(text)),
      ),
    ],
  );

  Widget _options() => Watch(
    on: model.binder.settings,
    read: () => model.automatic,
    builder: (_, automatic) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _method(automatic: automatic),
        if (automatic) ...[const SizedBox(height: 24), _detecting()],
      ],
    ),
  );

  /// 自動か手動か（FR-0001）。最後に選んだほうを、次も使う。
  Widget _method({required bool automatic}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Builder(builder: (context) => Text('撮影方法', style: Theme.of(context).textTheme.labelLarge)),
      const SizedBox(height: 4),
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: true, label: Text('自動で撮影')),
          ButtonSegment(value: false, label: Text('手動で撮影')),
        ],
        selected: {automatic},
        onSelectionChanged: (value) => model.changeSetting('automatic', value.first),
      ),
      const SizedBox(height: 8),
      Text(automatic ? '撮影範囲の画面が切り替わると、自動で撮影します。' : '「今すぐ撮影」または Ctrl＋Alt＋F9 を押したときだけ撮影します。'),
    ],
  );

  /// 自動で撮るときだけ使う設定。
  Widget _detecting() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Watch(
        on: model.binder.settings,
        read: () => model.binder.settings.value.sensitivity,
        builder: (_, sensitivity) => Choice(
          label: '変化の検出感度',
          help: 'どの程度の変化で撮影するかを選択してください。',
          choices: _sensitivities,
          value: sensitivity,
          onChanged: (value) => model.changeSetting('sensitivity', value),
        ),
      ),
      const SizedBox(height: 16),
      _TurnPages(model: model),
      Watch(on: model, read: () => model.turnPages, builder: (_, turning) => turning ? _turning() : const SizedBox()),
    ],
  );

  Widget _turning() => Padding(
    padding: const EdgeInsets.fromLTRB(40, 16, 0, 0),
    child: Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        Watch(
          on: model.binder.settings,
          read: () => model.binder.settings.value.turnDirection,
          builder: (_, direction) => Choice(
            label: 'ページ送りの方向',
            choices: _directions,
            value: direction,
            width: 180,
            onChanged: (value) => model.changeSetting('turn_direction', value),
          ),
        ),
        _MaxPages(model: model),
      ],
    ),
  );
}

/// ページも自動でめくるか（FR-0004）。
class _TurnPages extends StatefulWidget {
  const _TurnPages({required this.model});

  final CaptureModel model;

  @override
  State<_TurnPages> createState() => _TurnPagesState();
}

class _TurnPagesState extends State<_TurnPages> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Watch(
    on: Listenable.merge([_focus, widget.model]),
    read: () => (_focus.hasFocus, widget.model.turnPages),
    builder: (context, state) => MergeSemantics(
      child: FocusRing(
        focused: state.$1,
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(8),
          onTap: () => widget.model.setTurnPages(!state.$2),
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(focusNode: _focus, value: state.$2, onChanged: (value) => widget.model.setTurnPages(value!)),
                const Flexible(child: Text('自動ページ送り')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 自動でめくる上限（FR-0006）。空なら「なし」。
class _MaxPages extends StatefulWidget {
  const _MaxPages({required this.model});

  final CaptureModel model;

  @override
  State<_MaxPages> createState() => _MaxPagesState();
}

class _MaxPagesState extends State<_MaxPages> {
  late final _text = TextEditingController(text: _saved);

  String get _saved => '${widget.model.binder.settings.value.maxPages ?? ''}';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _change(String text) async {
    await widget.model.changeSetting('max_pages', int.tryParse(text));
    if (mounted && _text.text == text && _saved != text) {
      _text.text = _saved; // 保存できなかったので、今の設定に戻す
    }
  }

  @override
  Widget build(BuildContext context) => Labeled(
    label: '上限枚数',
    child: SizedBox(
      width: 320 * scaleOf(context),
      child: TextField(
        contextMenuBuilder: textMenu,
        controller: _text,
        keyboardType: TextInputType.number,
        inputFormatters: const [_PageCount()],
        onChanged: _change,
        decoration: const InputDecoration(hintText: 'なし', helperText: '1〜10000（半角数字）。空欄の場合は上限なし', helperMaxLines: 3),
      ),
    ),
  );
}

/// 1〜10000の半角数字だけを受け付ける。
class _PageCount extends TextInputFormatter {
  const _PageCount();

  static final _allowed = RegExp(r'^([1-9][0-9]{0,3}|10000)?$');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) =>
      _allowed.hasMatch(value.text) ? value : old;
}
