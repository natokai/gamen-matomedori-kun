import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../binder.dart';
import '../focus.dart';
import '../picture_text.dart';
import '../viewer.dart';
import '../watch.dart';
import '../widgets.dart';
import 'edit_model.dart';

/// 編集画面。一覧、選択、並べ替え、書き出し（DSN-0185）。
class EditView extends StatefulWidget {
  const EditView({super.key, required this.binder, required this.model, required this.onBack});

  final Binder binder;
  final EditModel model;

  /// 左上の「←」とEsc。拡大から一覧へ、一覧から、開く前の画面へ戻る。
  final VoidCallback onBack;

  @override
  State<EditView> createState() => _EditViewState();
}

class _EditViewState extends State<EditView> {
  final _gridFocus = FocusNode(debugLabel: '一覧');

  EditModel get model => widget.model;
  ValueNotifier<int> get _current => model.current;

  @override
  void dispose() {
    _gridFocus.dispose();
    super.dispose();
  }

  void _move(int steps) {
    if (model.order.isEmpty) {
      return;
    }
    final target = (_current.value + steps).clamp(0, model.order.length - 1);
    model.move(model.order[_current.value], target);
    _current.value = target;
  }

  void _toggle() {
    if (model.order.isNotEmpty) {
      model.toggle(model.order[_current.value]);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): model.undo,
      const SingleActivator(LogicalKeyboardKey.keyA, control: true): model.selectAll,
    },
    child: Scaffold(
      body: Watch(
        on: model,
        read: () => model.viewing,
        builder: (_, viewing) => viewing
            ? _viewer()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CopyArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Toolbar(model: model, onBack: widget.onBack),
                        _Message(model: model),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PictureGrid(
                      count: model.order.length,
                      current: _current,
                      onOpen: model.view,
                      focusNode: _gridFocus,
                      tile: _tile,
                      moreKeys: (columns) => {
                        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () => _move(1),
                        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => _move(-1),
                        const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => _move(columns),
                        const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => _move(-columns),
                        const SingleActivator(LogicalKeyboardKey.space): _toggle,
                      },
                    ),
                  ),
                ],
              ),
      ),
    ),
  );

  Widget _viewer() => Watch(
    on: Listenable.merge([model, _current]),
    read: () {
      final number = model.order[_current.value];
      return (_current.value, number);
    },
    builder: (_, shown) {
      final (index, number) = shown;
      return PictureViewer(
        path: widget.binder.imagePath(model.id, number),
        title: [titleOf(model.id), if (model.pages[number]!.duplicate) '重複'].join('　'),
        index: index,
        count: model.order.length,
        onIndex: (next) => _current.value = next,
        onClose: widget.onBack,
        text: PictureText(binder: widget.binder, image: widget.binder.sessionImage(model.id, number)),
      );
    },
  );

  // 選択や順番が変わったとき、変わった1枚だけを作り直す
  Widget _tile(int index, Size size, bool marked) => Watch(
    on: model,
    read: () {
      final number = model.order[index];
      return (number, model.isSelected(number));
    },
    builder: (context, shown) {
      final (number, selected) = shown;
      return DragTarget<int>(
        onWillAcceptWithDetails: (details) => details.data != number,
        onAcceptWithDetails: (details) {
          model.move(details.data, index);
          _current.value = index;
        },
        builder: (context, candidates, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: candidates.isEmpty ? null : Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Draggable<int>(
            data: number,
            feedback: Opacity(
              opacity: 0.8,
              child: SizedBox(
                width: size.width * 0.7,
                child: _PageImage(binder: widget.binder, session: model.id, number: number),
              ),
            ),
            child: _PageTile(
              binder: widget.binder,
              session: model.id,
              page: model.pages[number]!,
              position: index + 1,
              selected: selected,
              current: marked,
              onToggle: () {
                _gridFocus.requestFocus();
                _current.value = index;
                model.toggle(number);
              },
              onZoom: () => model.view(index),
            ),
          ),
        ),
      );
    },
  );
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.model, required this.onBack});

  final EditModel model;
  final VoidCallback onBack;

  bool get _running => model.export == ExportState.running;

  @override
  Widget build(BuildContext context) => ToolBar([
    Watch(
      on: model,
      read: () => model.canLeave,
      builder: (_, canLeave) => GoBack(onPressed: canLeave ? onBack : null),
    ),
    ActButton('元に戻す', on: model, enabled: () => model.canUndo, onPressed: model.undo),
    OutlinedButton(onPressed: model.selectAll, child: const Text('すべて選択')),
    OutlinedButton(onPressed: model.selectNone, child: const Text('すべて解除')),
    ActButton('PDFと画像を保存', on: model, enabled: () => model.canExport, onPressed: model.exportFiles, filled: true),
    Watch(
      on: model,
      read: () => model.selectedCount,
      builder: (context, count) =>
          Text('選択 $count／${model.order.length}枚', style: Theme.of(context).textTheme.titleMedium),
    ),
    _when(() => model.selectedCount == 0, () => const Text('保存する画像を1枚以上選択してください。')),
    _when(() => _running, _progress),
  ]);

  Widget _when(bool Function() shown, Widget Function() child) =>
      Watch(on: model, read: shown, builder: (_, shown) => shown ? child() : const SizedBox());

  Widget _progress() => Watch(
    on: model,
    read: () => (model.waitingForText, model.exportDone, model.exportTotal),
    builder: (_, shown) {
      final (waiting, done, total) = shown;
      return Semantics(liveRegion: true, child: Text(waiting ? '文字認識を処理中（$done／$total枚）' : '保存中（$done／$total枚）'));
    },
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.model});

  final EditModel model;

  @override
  Widget build(BuildContext context) => Watch(
    on: model,
    read: () => (model.message, model.exportFolder, model.exportFolderMissing),
    builder: (context, shown) => switch (shown) {
      (final String text, final folder, final folderMissing) => _box(context, text, folder, folderMissing),
      _ => const SizedBox(),
    },
  );

  Widget _box(BuildContext context, String text, String? folder, bool folderMissing) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(liveRegion: true, child: Text(text)),
          if (folder != null) LinkText('保存先：$folder', onOpen: model.openExportFolder, copyable: true),
          if (folderMissing) OutlinedButton(onPressed: model.chooseExportFolderAgain, child: const Text('保存先を変更')),
          IconButton(icon: const Icon(Icons.close, size: 20), tooltip: '通知を閉じる', onPressed: model.closeMessage),
        ],
      ),
    ),
  );
}

class _PageTile extends StatelessWidget {
  const _PageTile({
    required this.binder,
    required this.session,
    required this.page,
    required this.position,
    required this.selected,
    required this.current,
    required this.onToggle,
    required this.onZoom,
  });

  final Binder binder;
  final String session;
  final PageInfo page;
  final int position;
  final bool selected;
  final bool current;
  final VoidCallback onToggle;
  final VoidCallback onZoom;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final notes = [if (page.duplicate) '重複', if (page.manual) '手動'];
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      focused: current,
      label: ['$position枚目', selected ? '選択中' : '未選択', ...notes].join('、'),
      onTap: onToggle,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onToggle,
        onDoubleTap: onZoom,
        child: FocusRing(
          focused: current,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: selected ? colors.primary : colors.outline, width: selected ? 4 : 1),
                    ),
                    child: _PageImage(binder: binder, session: session, number: page.number),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      selected ? Icons.check_box : Icons.check_box_outline_blank,
                      color: selected ? colors.primary : colors.onSurface,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(['$position', ...notes].join('　'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 一覧の画像。縮小した画像がなければ、元の画像を小さく読む。
class _PageImage extends StatelessWidget {
  const _PageImage({required this.binder, required this.session, required this.number});

  final Binder binder;
  final String session;
  final int number;

  @override
  Widget build(BuildContext context) => Image.file(
    File(binder.thumbnailPath(session, number)),
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) => SmallPicture(binder.imagePath(session, number)),
  );
}
