import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../explained.dart';
import '../watch.dart';
import '../widgets.dart';
import 'manual_model.dart';
import 'manual_text.dart';

/// マニュアルの画面（FR-0117）。目次で章を選ぶと、その章の説明に替わる。
class ManualView extends StatelessWidget {
  const ManualView({super.key, required this.model});

  final ManualModel model;

  @override
  Widget build(BuildContext context) => Watch(
    on: model.opened,
    read: () => model.opened.value,
    builder: (_, chapter) => switch (chapter) {
      null => ScrollPage(
        title: 'マニュアル',
        children: [
          for (final chapter in manual)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Entry(chapter, onOpen: () => model.open(chapter), autofocus: chapter == model.last),
            ),
        ],
      ),
      final chapter => CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): model.back},
        child: _ChapterPage(chapter, onBack: model.back),
      ),
    },
  );
}

/// 目次の1行。章の題名と、その内容。
class _Entry extends StatelessWidget {
  const _Entry(this.chapter, {required this.onOpen, required this.autofocus});

  final Chapter chapter;
  final VoidCallback onOpen;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OutlinedButton(
      autofocus: autofocus,
      onPressed: onOpen,
      style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20, vertical: 14))),
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(chapter.title, style: theme.textTheme.titleMedium),
                Text(chapter.summary, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

class _ChapterPage extends StatefulWidget {
  const _ChapterPage(this.chapter, {required this.onBack});

  final Chapter chapter;
  final VoidCallback onBack;

  @override
  State<_ChapterPage> createState() => _ChapterPageState();
}

class _ChapterPageState extends State<_ChapterPage> {
  final _back = FocusNode();

  @override
  void initState() {
    super.initState();
    // 開いてすぐ、Escで戻れるように
    WidgetsBinding.instance.addPostFrameCallback((_) => _back.requestFocus());
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollPage(
    title: widget.chapter.title,
    back: GoBack(focusNode: _back, onPressed: widget.onBack),
    children: [
      for (final part in widget.chapter.parts)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Panel(
            title: part.title,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final (index, step) in part.steps.indexed) _step(context, index + 1, step),
                if (part.items.isNotEmpty) ExplainedList(part.items),
              ],
            ),
          ),
        ),
    ],
  );

  /// 番号を左に置き、折り返した行の頭をそろえる。
  Widget _step(BuildContext context, int number, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 28 * scaleOf(context), child: Text('$number.')),
      Expanded(child: Text(text)),
    ],
  );
}
