import 'package:flutter/material.dart';

import 'search_condition.dart';
import 'widgets.dart';

/// 日付の欄。手で入力するか、カレンダーで選ぶ。
class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.text, required this.onDone, this.error});

  final String label;
  final TextEditingController text;

  /// Enterを押したか、欄を離れて、入力を終えたとき。
  final VoidCallback onDone;

  /// 入力した日付を使えない理由。
  final String? error;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) => focused ? null : onDone(),
    child: TextField(
      controller: text,
      decoration: InputDecoration(
        labelText: label,
        hintText: '2026-12-25',
        errorText: error,
        errorMaxLines: 4,
        suffixIcon: IconButton(
          icon: const Icon(Icons.calendar_month),
          tooltip: '$labelをカレンダーで選択',
          onPressed: () => _pick(context),
        ),
      ),
      contextMenuBuilder: textMenu,
      onEditingComplete: onDone,
    ),
  );

  Future<void> _pick(BuildContext context) async {
    final day = await showDialog<DateTime>(
      context: context,
      barrierLabel: 'キャンセル',
      animationStyle: MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null,
      builder: (_) => _Calendar(title: label, now: readDay(text.text)),
    );
    if (day != null) {
      text.text = dayText(day);
    }
  }
}

/// 日付を1つ選ぶ。年と月も、ここで替えられる。
class _Calendar extends StatefulWidget {
  const _Calendar({required this.title, required this.now});

  final String title;

  /// 今の日付。なければ null。
  final DateTime? now;

  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> {
  static final _first = DateTime(2000);
  static final _last = DateTime(2099, 12, 31);

  late DateTime? _day = switch (widget.now) {
    final DateTime day when !day.isBefore(_first) && !day.isAfter(_last) => day,
    _ => null,
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    title: Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
    content: SizedBox(
      width: 320,
      child: CalendarDatePicker(
        initialDate: _day,
        firstDate: _first,
        lastDate: _last,
        onDateChanged: (day) => setState(() => _day = day),
      ),
    ),
    actions: [
      OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
      FilledButton(onPressed: _day == null ? null : () => Navigator.pop(context, _day), child: const Text('決定')),
    ],
  );
}
