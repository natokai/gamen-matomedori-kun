import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Flutterの部品（カレンダー、右クリックの一覧）が使う、日本語の文言。
class Japanese extends DefaultMaterialLocalizations {
  const Japanese();

  static const LocalizationsDelegate<MaterialLocalizations> delegate = _Delegate();

  static const _weekdays = ['日', '月', '火', '水', '木', '金', '土'];

  @override
  List<String> get narrowWeekdays => _weekdays;

  @override
  String formatMonthYear(DateTime date) => '${date.year}年${date.month}月';

  @override
  String formatFullDate(DateTime date) =>
      '${date.year}年${date.month}月${date.day}日 ${_weekdays[date.weekday % DateTime.daysPerWeek]}曜日';

  @override
  String get previousMonthTooltip => '前の月';
  @override
  String get nextMonthTooltip => '次の月';
  @override
  String get selectYearSemanticsLabel => '年を選択';
  @override
  String get currentDateLabel => '今日';
  @override
  String get selectedDateLabel => '選択中';

  @override
  String get cutButtonLabel => '切り取り';
  @override
  String get copyButtonLabel => 'コピー';
  @override
  String get pasteButtonLabel => '貼り付け';
  @override
  String get selectAllButtonLabel => 'すべて選択';
}

class _Delegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _Delegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) => SynchronousFuture(const Japanese());

  @override
  bool shouldReload(_Delegate old) => false;
}
