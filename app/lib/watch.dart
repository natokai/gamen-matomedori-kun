import 'package:flutter/widgets.dart';

/// [on] から知らせが届くたびに [read] で値を取り出し、値が変わったときだけ作り直す（DSN-0131）。
/// いくつかの値を使うときは、レコードにまとめて返す。
class Watch<T> extends StatefulWidget {
  const Watch({super.key, required this.on, required this.read, required this.builder});

  final Listenable on;
  final T Function() read;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<Watch<T>> createState() => _WatchState<T>();
}

class _WatchState<T> extends State<Watch<T>> {
  late T _value = widget.read();

  @override
  void initState() {
    super.initState();
    widget.on.addListener(_check);
  }

  @override
  void didUpdateWidget(Watch<T> old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) {
      old.on.removeListener(_check);
      widget.on.addListener(_check);
    }
    _value = widget.read();
  }

  @override
  void dispose() {
    widget.on.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final next = widget.read();
    if (next != _value) {
      setState(() => _value = next);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}
