import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'focus.dart';
import 'theme.dart';
import 'watch.dart';
import 'zoom.dart';

/// 押せるかどうかが変わったときだけ、作り直すボタン。
class ActButton extends StatelessWidget {
  const ActButton(
    this.label, {
    super.key,
    required this.on,
    required this.enabled,
    required this.onPressed,
    this.filled = false,
  });

  final String label;
  final Listenable on;
  final bool Function() enabled;
  final VoidCallback onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) => Watch(
    on: on,
    read: enabled,
    builder: (_, enabled) => filled
        ? FilledButton(onPressed: enabled ? onPressed : null, child: Text(label))
        : OutlinedButton(onPressed: enabled ? onPressed : null, child: Text(label)),
  );
}

/// 前の画面に戻る操作。どの画面でも、左上に置く。
class GoBack extends StatelessWidget {
  const GoBack({super.key, required this.onPressed, this.focusNode});

  /// 戻れないときは null。
  final VoidCallback? onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) =>
      IconButton(icon: const Icon(Icons.arrow_back), tooltip: '戻る', focusNode: focusNode, onPressed: onPressed);
}

/// アプリの外で開くもの。青い文字と下線で示す。
class LinkText extends StatelessWidget {
  const LinkText(this.text, {super.key, required this.onOpen, this.label, this.copyable = false});

  final String text;
  final VoidCallback onOpen;

  /// 読み上げの名前。なければ text を読む。
  final String? label;

  /// 場所のように、文字列そのものを使いたいもの。なぞってコピーできるようにする（FR-0116）。
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return TextButton(
      onPressed: onOpen,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6, vertical: 4)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundBuilder: copyable ? (_, _, child) => child ?? const SizedBox() : null,
      ),
      child: Text(
        text,
        semanticsLabel: label,
        style: TextStyle(color: color, decoration: TextDecoration.underline, decorationColor: color),
      ),
    );
  }
}

/// 書き出したPDFを開くリンク。開くPDFがなければ、[none] と示す。
class PdfLink extends StatelessWidget {
  const PdfLink({super.key, required this.title, required this.onOpen, this.none = 'PDF未作成'});

  /// 撮った日時。読み上げで、どのPDFかを示す。
  final String title;
  final VoidCallback? onOpen;
  final String none;

  @override
  Widget build(BuildContext context) => switch (onOpen) {
    final VoidCallback open => LinkText('PDFを開く', label: '$titleのPDFを開く', onOpen: open),
    null => Padding(padding: const EdgeInsets.all(6), child: Text(none)),
  };
}

/// 見出しと、あれば説明を、欄の上に置く。
class Labeled extends StatelessWidget {
  const Labeled({super.key, required this.label, required this.child, this.help});

  final String label;
  final String? help;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        if (help case final String help) ...[Text(help), const SizedBox(height: 8)],
        child,
      ],
    ),
  );
}

/// プルダウンで1つを選ぶ。
class Choice<T> extends StatefulWidget {
  const Choice({
    super.key,
    required this.label,
    required this.choices,
    required this.value,
    required this.onChanged,
    this.help,
    this.width = 280,
  });

  final String label;
  final String? help;
  final Map<T, String> choices;
  final T value;
  final ValueChanged<T> onChanged;
  final double width;

  @override
  State<Choice<T>> createState() => _ChoiceState<T>();
}

class _ChoiceState<T> extends State<Choice<T>> {
  final _menu = MenuController();
  final _focus = FocusNode();
  bool _open = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final width = widget.width * scaleOf(context);
    return Labeled(
      label: widget.label,
      help: widget.help,
      child: MenuAnchor(
        controller: _menu,
        childFocusNode: _focus,
        onOpen: () => setState(() => _open = true),
        onClose: () => setState(() => _open = false),
        style: MenuStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          backgroundColor: WidgetStatePropertyAll(colors.surface),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(side: BorderSide(color: colors.outline))),
        ),
        menuChildren: [
          for (final MapEntry(:key, :value) in widget.choices.entries)
            MenuItemButton(
              autofocus: key == widget.value,
              onPressed: () => widget.onChanged(key),
              style: _itemStyle(colors, width),
              child: Text(value),
            ),
        ],
        builder: (_, _, _) => SizedBox(
          width: width,
          child: OutlinedButton(
            focusNode: _focus,
            onPressed: () => _open ? _menu.close() : _menu.open(),
            style: rowButton.copyWith(
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
              foregroundColor: WidgetStatePropertyAll(colors.onSurface),
              side: WidgetStatePropertyAll(
                _open ? BorderSide(color: colors.primary, width: 2) : BorderSide(color: colors.outline),
              ),
            ),
            child: Row(
              children: [
                Expanded(child: Text(widget.choices[widget.value] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis)),
                const Icon(Icons.expand_more, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// マウスを重ねるか、矢印で移った1行を、塗って示す。
  ButtonStyle _itemStyle(ColorScheme colors, double width) => ButtonStyle(
    visualDensity: VisualDensity.standard, // 枠と同じ幅にする
    minimumSize: WidgetStatePropertyAll(Size(width, 40)),
    maximumSize: WidgetStatePropertyAll(Size(width, double.infinity)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
    shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused) ? colors.primary : null,
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused) ? colors.onPrimary : colors.onSurface,
    ),
  );
}

/// 文字の大きさの設定が、初めの何倍か。
double scaleOf(BuildContext context) => MediaQuery.textScalerOf(context).scale(14) / 14;

/// 関係のあるものを、1つの面にまとめる。
class Panel extends StatelessWidget {
  const Panel({super.key, this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final String title) ...[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
          ],
          child,
        ],
      ),
    );
  }
}

/// 画面の題名。
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key, this.back});

  final String text;
  final Widget? back;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
    child: Row(
      spacing: 8,
      children: [
        ?back,
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        ),
      ],
    ),
  );
}

/// 題名の下に、上から順に並べる画面。文字列はコピーできる。
class ScrollPage extends StatelessWidget {
  const ScrollPage({super.key, required this.title, required this.children, this.back});

  final String title;

  /// 題名の左に置く、前の画面に戻る操作。
  final Widget? back;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: CopyArea(
      child: PlainScroll(
        builder: (zoom) => SingleChildScrollView(
          child: Scaled(
            scale: zoom,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PageTitle(title, back: back),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 画像の並びの上に置く、題名と操作。編集と閲覧で使う。
class ToolBar extends StatelessWidget {
  const ToolBar(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children),
  );
}

/// 画像を並べた一覧。矢印、Home、Endで動き、Enterで開く。編集と閲覧で使う。
class PictureGrid extends StatefulWidget {
  const PictureGrid({
    super.key,
    required this.count,
    required this.current,
    required this.onOpen,
    required this.tile,
    required this.focusNode,
    this.moreKeys,
    this.captionLines = 2,
    this.autofocus = true,
  });

  final int count;

  /// 操作しているもの。画面の外なら、見えるところまで動かす。
  final ValueNotifier<int> current;
  final ValueChanged<int> onOpen;

  /// marked は、キーで操作しているものか。これが変わったときは、その1枚だけを作り直す。
  final Widget Function(int index, Size size, bool marked) tile;
  final FocusNode focusNode;

  /// 画像の下に置く文字の行数。
  final int captionLines;

  /// 出たときに、キーで操作できるようにするか。検索の結果では、Enterを続けて押したときに開かないよう、しない。
  final bool autofocus;

  /// 画面ごとに加えるキー。1段の枚数を受け取る。
  final Map<ShortcutActivator, VoidCallback> Function(int columns)? moreKeys;

  @override
  State<PictureGrid> createState() => _PictureGridState();
}

class _PictureGridState extends State<PictureGrid> {
  static const _gap = 12.0;

  final _scroll = ScrollController();
  late final _marks = Listenable.merge([widget.focusNode, widget.current]);
  int _columns = 1;
  double _rowHeight = 1; // スクロールの量と同じ、拡大しない大きさ

  @override
  void initState() {
    super.initState();
    widget.current.addListener(_reveal);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reveal();
      if (mounted && widget.autofocus) {
        widget.focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    widget.current.removeListener(_reveal);
    _scroll.dispose();
    super.dispose();
  }

  void _reveal() {
    if (!_scroll.hasClients) {
      return;
    }
    final top = widget.current.value ~/ _columns * _rowHeight;
    final view = _scroll.position;
    if (top < view.pixels) {
      _scroll.jumpTo(top);
    } else if (top + _rowHeight > view.pixels + view.viewportDimension) {
      _scroll.jumpTo(min(view.maxScrollExtent, top + _rowHeight - view.viewportDimension));
    }
  }

  void _go(int index) => widget.current.value = index.clamp(0, max(0, widget.count - 1));

  Map<ShortcutActivator, VoidCallback> get _keys => {
    const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(widget.current.value + 1),
    const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(widget.current.value - 1),
    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _go(widget.current.value + _columns),
    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _go(widget.current.value - _columns),
    const SingleActivator(LogicalKeyboardKey.home): () => _go(0),
    const SingleActivator(LogicalKeyboardKey.end): () => _go(widget.count - 1),
    const SingleActivator(LogicalKeyboardKey.enter): () => widget.onOpen(widget.current.value),
    ...?widget.moreKeys?.call(_columns),
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = scaleOf(context);
      final width = constraints.maxWidth - _gap * 2;
      _columns = max(1, width ~/ max(240, 170 * scale));
      final tileWidth = (width - _gap * (_columns - 1)) / _columns;
      // 画像は16:9の枠に収め、下に文字の行を置く
      final tileHeight = tileWidth * 9 / 16 + (16 + 22 * widget.captionLines) * scale;
      return CallbackShortcuts(
        bindings: _keys,
        child: Focus(
          focusNode: widget.focusNode,
          child: PlainScroll(
            builder: (zoom) {
              _rowHeight = (tileHeight + _gap) * zoom;
              return GridView.builder(
                controller: _scroll,
                padding: EdgeInsets.symmetric(horizontal: _gap * zoom),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _columns,
                  mainAxisSpacing: _gap * zoom,
                  crossAxisSpacing: _gap * zoom,
                  mainAxisExtent: tileHeight * zoom,
                ),
                itemCount: widget.count,
                itemBuilder: (context, index) => Scaled(
                  scale: zoom,
                  child: Watch(
                    on: _marks,
                    read: () => widget.focusNode.hasFocus && index == widget.current.value,
                    builder: (context, marked) => widget.tile(index, Size(tileWidth, tileHeight), marked),
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
  );
}

/// 見るだけの1枚。押すと開く。
class PictureTile extends StatelessWidget {
  const PictureTile({
    super.key,
    required this.path,
    required this.caption,
    required this.current,
    required this.onOpen,
    this.label,
    this.lines = 2,
  });

  /// 出す画像がなければ null。
  final String? path;
  final String caption;

  /// 読み上げの名前。なければ caption を読む。
  final String? label;
  final bool current;
  final int lines;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      button: true,
      focused: current,
      label: label ?? caption,
      onTap: onOpen,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onOpen,
        child: FocusRing(
          focused: current,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(border: Border.all(color: colors.outlineVariant)),
                    child: switch (path) {
                      final String path => SmallPicture(path),
                      null => const Center(child: Text('画像なし')),
                    },
                  ),
                ),
                const SizedBox(height: 4),
                Text(caption, maxLines: lines, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 元の画像を、一覧の大きさで読む。
class SmallPicture extends StatelessWidget {
  const SmallPicture(this.path, {super.key});

  final String path;

  @override
  Widget build(BuildContext context) => Image.file(
    File(path),
    fit: BoxFit.contain,
    cacheWidth: 480,
    errorBuilder: (_, _, _) => const Center(child: Text('画像を読み込めません')),
  );
}

/// 中の文字列を、選んでコピーできるようにする（FR-0116）。
/// マウスでなぞるほか、Tabでここに移り、Ctrl＋Aで全部を選んで、Ctrl＋Cでコピーできる。
class CopyArea extends StatefulWidget {
  const CopyArea({super.key, required this.child});

  final Widget child;

  @override
  State<CopyArea> createState() => _CopyAreaState();
}

class _CopyAreaState extends State<CopyArea> {
  final _focus = FocusNode(debugLabel: '文字列');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Watch(
    on: _focus,
    read: () => _focus.hasPrimaryFocus,
    builder: (context, focused) => FocusRing(
      focused: focused,
      child: SelectionArea(
        focusNode: _focus,
        contextMenuBuilder: (context, region) =>
            _textMenu(context, region.context, region.contextMenuAnchors, region.contextMenuButtonItems),
        child: widget.child,
      ),
    ),
  );
}

/// 入力する欄の、右クリックの一覧。
Widget textMenu(BuildContext context, EditableTextState field) =>
    _textMenu(context, field.context, field.contextMenuAnchors, field.contextMenuButtonItems);

/// 画面を拡大していても、押した場所に出す。
/// 押した場所は窓の座標で届くので、中の座標に直す。Flutterは [area] の位置も窓の座標のまま引くので、その差を戻す。
Widget _textMenu(
  BuildContext context,
  BuildContext area,
  TextSelectionToolbarAnchors at,
  List<ContextMenuButtonItem> items,
) {
  final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject()! as RenderBox;
  final origin = (area.findRenderObject()! as RenderBox).localToGlobal(Offset.zero);
  final menu = AdaptiveTextSelectionToolbar.buttonItems(
    anchors: TextSelectionToolbarAnchors(primaryAnchor: overlay.globalToLocal(at.primaryAnchor)),
    buttonItems: items,
  );
  return Transform.translate(offset: origin - overlay.globalToLocal(origin), child: menu);
}
