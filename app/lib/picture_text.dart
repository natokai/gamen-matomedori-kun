import 'dart:async';

import 'package:flutter/material.dart';

import 'binder.dart';
import 'widgets.dart';
import 'zoom.dart';

/// 拡大した画像の横に出す、読み取った文字。選んでコピーできる（FR-0065）。
class PictureText extends StatefulWidget {
  const PictureText({super.key, required this.binder, required this.image});

  final Binder binder;
  final ImagePlace image;

  @override
  State<PictureText> createState() => _PictureTextState();
}

class _PictureTextState extends State<PictureText> {
  List<String>? _lines;
  String? _message;
  int? _left;

  @override
  void initState() {
    super.initState();
    widget.binder.reading.addListener(_onReading);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PictureText old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) {
      _lines = null;
      _message = null;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    widget.binder.reading.removeListener(_onReading);
    super.dispose();
  }

  /// 見ている間に読み取りが進んだら、出し直す。
  void _onReading() {
    final left = widget.binder.reading.value.left;
    if (_lines == null && left != _left) {
      _left = left;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final image = widget.image;
    List<String>? lines;
    String? message;
    try {
      final reply = await widget.binder.client.send('read_text', image.toJson());
      lines = (reply['lines'] as List<Object?>?)?.cast<String>();
      message = switch (lines) {
        null when widget.binder.reading.value.failed => widget.binder.reading.value.text,
        null when widget.binder.reading.value.done => 'この画像の文字を認識できませんでした。',
        null => '文字認識の処理待ちです。完了後に表示されます。',
        [] => '文字は検出されませんでした。',
        _ => null,
      };
    } on Object catch (error) {
      message = explain(error, widget.binder.record, 'read_text');
    }
    // 返事を待つ間に、別の画像へ移っていることがある
    if (mounted && image == widget.image) {
      setState(() {
        _lines = lines;
        _message = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => CopyArea(
    child: PlainScroll(
      builder: (zoom) => SingleChildScrollView(
        child: Scaled(
          scale: zoom,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SelectionContainer.disabled(child: Text('認識テキスト', style: Theme.of(context).textTheme.titleMedium)),
                const SizedBox(height: 8),
                if (_message case final String message) Text(message),
                if (_lines case final List<String> lines) Text(lines.join('\n')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
