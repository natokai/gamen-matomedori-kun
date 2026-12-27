import 'package:flutter/material.dart';

import 'widgets.dart';

/// 名前と、その説明。
typedef Explained = (String name, String text);

/// 名前と説明を、線で区切って縦に並べる。マニュアルと注意事項で使う。
class ExplainedList extends StatelessWidget {
  const ExplainedList(this.items, {super.key});

  final List<Explained> items;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, area) {
      final side = 200 * scaleOf(context);
      final beside = area.maxWidth > side * 2.5;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, (name, text)) in items.indexed) ...[
            if (index > 0) const Divider(height: 25),
            _row(name, text, side: beside ? side : null),
          ],
        ],
      );
    },
  );

  /// 名前を左の [side] の幅に、説明を右に置く。狭いときは null とし、上下に置く。
  Widget _row(String name, String text, {double? side}) {
    final label = Text(name, style: const TextStyle(fontWeight: FontWeight.bold));
    return side == null
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [label, Text(text)])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              SizedBox(width: side, child: label),
              Expanded(child: Text(text)),
            ],
          );
  }
}
