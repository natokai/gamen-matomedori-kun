import 'package:flutter/material.dart';

import 'binder.dart';
import 'watch.dart';
import 'widgets.dart';
import 'zoom.dart';

/// 表の1列。compare があれば、見出しで並べ替えられる。
class RecordColumn<T> {
  const RecordColumn(this.label, {required this.flex, required this.cell, this.compare});

  final String label;
  final int flex;
  final Widget Function(T record) cell;
  final int Function(T a, T b)? compare;
}

/// 閲覧と撮影履歴で共通の列。日時、リンク、枚数の順に並べる。
List<RecordColumn<T>> recordColumns<T>({
  required String Function(T record) idOf,
  required bool Function(T record) hasPdf,
  required Widget Function(T record) link,
  required int? Function(T record) countOf,
}) => [
  RecordColumn(
    '日時',
    flex: 5,
    cell: (record) => Text(titleOf(idOf(record))),
    compare: (a, b) => idOf(a).compareTo(idOf(b)),
  ),
  RecordColumn('リンク', flex: 3, cell: link, compare: (a, b) => (hasPdf(a) ? 1 : 0).compareTo(hasPdf(b) ? 1 : 0)),
  RecordColumn(
    '枚数',
    flex: 2,
    cell: (record) => Text(countText(countOf(record))),
    compare: (a, b) => (countOf(a) ?? 0).compareTo(countOf(b) ?? 0),
  ),
];

/// 枚数。分からなければ「—」。
String countText(int? count) => count == null ? '—' : '$count枚';

/// どの列で、どちら向きに並べるか。
@immutable
class RecordOrder {
  const RecordOrder(this.column, {required this.ascending});

  /// 日時の列の、新しい順。
  static const newest = RecordOrder(0, ascending: false);

  final int column;
  final bool ascending;

  /// 同じ列をもう一度選ぶと、逆の順にする。
  RecordOrder choose(int next) => RecordOrder(next, ascending: next == column && !ascending);

  @override
  bool operator ==(Object other) => other is RecordOrder && other.column == column && other.ascending == ascending;

  @override
  int get hashCode => Object.hash(column, ascending);
}

/// 記録の一覧表。見出しで並べ替え、行の右端に操作を置く。狭ければ、1件を縦に積む。
class RecordTable<T> extends StatelessWidget {
  const RecordTable({
    super.key,
    required this.columns,
    required this.records,
    required this.order,
    required this.idOf,
    required this.actions,
    required this.headerFocus,
  });

  final List<RecordColumn<T>> columns;
  final List<T> records;
  final ValueNotifier<RecordOrder> order;

  /// 日時から始まる名前。同じ値の中は、この名前の新しい順に並べる。
  final String Function(T record) idOf;
  final Widget Function(T record) actions;

  /// 先頭の見出し。行を削除した後に、操作の場所を移す先。
  final FocusNode headerFocus;

  /// 表にする、いちばん狭い幅（文字の大きさが初めのとき）。
  static const _tableWidth = 700.0;
  static const _actionsWidth = 240.0;

  List<T> _sorted(RecordOrder order) {
    final compare = columns[order.column].compare!;
    return [...records]..sort((a, b) {
      final found = order.ascending ? compare(a, b) : compare(b, a);
      return found != 0 ? found : idOf(b).compareTo(idOf(a));
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, area) {
      final wide = area.maxWidth >= _tableWidth * scaleOf(context);
      return Watch(
        on: order,
        read: () => order.value,
        builder: (context, order) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: _header(context, order, wide)),
            const Divider(height: 1, indent: 24, endIndent: 24),
            Expanded(child: _rows(_sorted(order), wide)),
          ],
        ),
      );
    },
  );

  Widget _header(BuildContext context, RecordOrder order, bool wide) {
    final labels = [for (final (index, column) in columns.indexed) _label(index, column, order)];
    if (!wide) {
      return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: labels);
    }
    return Row(
      children: [
        for (final (index, label) in labels.indexed)
          Expanded(
            flex: columns[index].flex,
            child: Align(alignment: Alignment.centerLeft, child: label),
          ),
        SizedBox(width: _actionsWidth * scaleOf(context)),
      ],
    );
  }

  Widget _label(int index, RecordColumn<T> column, RecordOrder now) {
    const bold = TextStyle(fontWeight: FontWeight.bold);
    if (column.compare == null) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Text(column.label, style: bold),
      );
    }
    final sorted = now.column == index;
    final direction = switch ((sorted, now.ascending)) {
      (false, _) => '',
      (_, true) => '、昇順',
      (_, false) => '、降順',
    };
    return TextButton(
      focusNode: index == 0 ? headerFocus : null,
      style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8))),
      onPressed: () => order.value = now.choose(index),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(column.label, semanticsLabel: '${column.label}で並べ替え$direction', style: bold),
          if (sorted) Icon(now.ascending ? Icons.arrow_upward : Icons.arrow_downward, size: 16),
        ],
      ),
    );
  }

  Widget _rows(List<T> sorted, bool wide) => PlainScroll(
    builder: (zoom) => ListView.builder(
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final record = sorted[index];
        return Scaled(
          key: ValueKey(idOf(record)),
          scale: zoom,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
            ),
            child: wide ? _wideRow(context, record) : _stacked(record),
          ),
        );
      },
    ),
  );

  Widget _wideRow(BuildContext context, T record) => Row(
    children: [
      for (final column in columns)
        Expanded(
          flex: column.flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Align(alignment: Alignment.centerLeft, child: column.cell(record)),
          ),
        ),
      SizedBox(width: _actionsWidth * scaleOf(context), child: actions(record)),
    ],
  );

  Widget _stacked(T record) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Wrap(
          spacing: 16,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [for (final column in columns) column.cell(record)],
        ),
      ),
      const SizedBox(height: 8),
      actions(record),
    ],
  );
}

/// 行の右端に、横に並べる操作。
class RecordActions extends StatelessWidget {
  const RecordActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: children);
}
