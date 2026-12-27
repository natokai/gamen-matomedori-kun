import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'binder.dart';
import 'date_field.dart';
import 'search_condition.dart';
import 'theme.dart';
import 'watch.dart';
import 'widgets.dart';
import 'worker.dart';
import 'zoom.dart';

/// 閲覧と撮影履歴で共通の画面の形。題名の下に、検索の条件、知らせ、件数を置き、その下に [child] を出す。
class SearchPage extends StatelessWidget {
  const SearchPage({super.key, required this.title, required this.model, required this.child});

  final String title;
  final Worker model;
  final Widget child;

  // スクロールするところが2つあるので、CopyArea も分ける。1つで包むと、一覧の文字をなぞっても選べない
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, area) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 窓が低いときは、条件の側を動かして見る。一覧の場所を残すため
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: area.maxHeight * 0.6),
          child: CopyArea(
            child: PlainScroll(
              builder: (zoom) => SingleChildScrollView(
                child: Scaled(
                  scale: zoom,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      PageTitle(title),
                      PageLine([_Conditions(model: model)]),
                      WorkerMessage(model: model),
                      _found(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(child: CopyArea(child: child)),
      ],
    ),
  );

  Widget _found() => Watch(
    on: model,
    read: () => (model.count, model.total, model.condition.words != null, model.searchedTooEarly),
    builder: (_, shown) => switch (shown) {
      (null, _, _, _) => const SizedBox(),
      (final int count, final total, final byWords, final early) => PageLine([
        Semantics(liveRegion: true, child: Text(total == null || count == total ? '$count件' : '$count件／全$total件')),
        if (byWords) _reading(early: early),
      ]),
    },
  );

  /// 「見つからない」と「まだ読んでいない」を区別できるように示す（FR-0105）。
  Widget _reading({required bool early}) => ValueListenableBuilder(
    valueListenable: model.binder.reading,
    builder: (_, reading, _) => Text([reading.text, if (reading.done && early) '再度検索すると、追加で認識された画像も対象になります。'].join()),
  );
}

/// 画面の左右の余白をそろえた1行。入りきらなければ折り返す。
class PageLine extends StatelessWidget {
  const PageLine(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
    child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children),
  );
}

/// 処理の結果の知らせ。保存先が使えないときは、設定へ移れるようにする。
class WorkerMessage extends StatelessWidget {
  const WorkerMessage({super.key, required this.model});

  final Worker model;

  @override
  Widget build(BuildContext context) => Watch(
    on: model,
    read: () => (model.message, model.failure == 'export_folder_unavailable'),
    builder: (_, shown) => switch (shown) {
      (final String message, final folderMissing) => PageLine([
        Semantics(liveRegion: true, child: Text(message)),
        if (folderMissing)
          OutlinedButton(onPressed: () => model.binder.screen.value = Screen.settings, child: const Text('設定を開く')),
      ]),
      _ => const SizedBox(),
    },
  );
}

/// 開始日、終了日、キーワード。入力が止まると検索する。「検索」か、キーワードの欄のEnterでは、すぐに検索する。
class _Conditions extends StatefulWidget {
  const _Conditions({required this.model});

  final Worker model;

  @override
  State<_Conditions> createState() => _ConditionsState();
}

class _ConditionsState extends State<_Conditions> {
  /// 入力が止まってから、検索するまでの時間。
  static const _pause = Duration(milliseconds: 400);

  late final _first = TextEditingController(text: model.asked.first);
  late final _last = TextEditingController(text: model.asked.last);
  late final _words = TextEditingController(text: model.asked.words);
  late final _all = [_first, _last, _words];
  Timer? _timer;
  String? _firstError;
  String? _lastError;

  Worker get model => widget.model;

  @override
  void initState() {
    super.initState();
    for (final text in _all) {
      text.addListener(_onInput);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final text in _all) {
      text.dispose();
    }
    super.dispose();
  }

  /// 日本語の変換が終わり、入力が止まるまで待つ。
  void _onInput() {
    _timer?.cancel();
    if (_all.every((text) => text.value.composing.isCollapsed)) {
      _timer = Timer(_pause, _onPause);
    }
  }

  /// 日付は入力の途中かもしれないので、まだ使えなくても、理由は示さない。
  void _onPause() {
    final (wanted, _, _) = _read();
    if (wanted != null) {
      _showErrors(null, null);
      if (wanted != model.asked) {
        model.search(wanted);
      }
    }
  }

  void _search() {
    final wanted = _finishDates();
    _timer?.cancel();
    if (wanted != null) {
      model.search(wanted);
    }
  }

  /// 読めた日付を決まった形に直し、使えない日付には理由を示す。
  SearchCondition? _finishDates() {
    for (final field in [_first, _last]) {
      final day = readDay(field.text);
      if (day != null && field.text != dayText(day)) {
        field.text = dayText(day);
      }
    }
    final (wanted, firstError, lastError) = _read();
    _showErrors(firstError, lastError);
    return wanted;
  }

  void _showErrors(String? first, String? last) {
    if (first != _firstError || last != _lastError) {
      setState(() {
        _firstError = first;
        _lastError = last;
      });
    }
  }

  /// 入力した条件。使えない日付があれば null と、開始日と終了日それぞれの理由。
  (SearchCondition?, String?, String?) _read() {
    final (first, firstError) = _readDate(_first);
    final (last, lastError) = _readDate(_last);
    if (firstError != null || lastError != null) {
      return (null, firstError, lastError);
    }
    if (first != null && last != null && last.compareTo(first) < 0) {
      return (null, null, '開始日以降の日付を入力してください。');
    }
    final words = _words.text.trim();
    return (SearchCondition(first: first, last: last, words: words.isEmpty ? null : words), null, null);
  }

  (String?, String?) _readDate(TextEditingController field) {
    if (field.text.trim().isEmpty) {
      return (null, null);
    }
    final day = readDay(field.text);
    return day == null ? (null, '「2026-12-25」の形式で、実在する日付を入力してください。') : (dayText(day), null);
  }

  void _clear() {
    for (final text in _all) {
      text.clear();
    }
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final scale = scaleOf(context);
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        SizedBox(
          width: 180 * scale,
          child: DateField(label: '開始日', text: _first, error: _firstError, onDone: _finishDates),
        ),
        SizedBox(
          width: 180 * scale,
          child: DateField(label: '終了日', text: _last, error: _lastError, onDone: _finishDates),
        ),
        SizedBox(
          width: 280 * scale,
          child: TextField(
            controller: _words,
            decoration: const InputDecoration(labelText: '画像中のキーワード', suffixIcon: Icon(Icons.search)),
            inputFormatters: [LengthLimitingTextInputFormatter(200)],
            contextMenuBuilder: textMenu,
            // 欄から離れない。続けてEnterを押しても、結果の画像を開かないようにする
            onEditingComplete: _search,
          ),
        ),
        FilledButton(style: rowButton, onPressed: _search, child: const Text('検索')),
        OutlinedButton(style: rowButton, onPressed: _clear, child: const Text('条件をクリア')),
      ],
    );
  }
}
