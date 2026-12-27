import 'package:flutter/foundation.dart';

/// 一覧を絞り込む条件。閲覧と撮影履歴で使う。決めていない項目は null。
@immutable
class SearchCondition {
  const SearchCondition({this.first, this.last, this.words});

  /// 撮影した日付の範囲（2026-12-25 の形）。どちらの日も含む。
  final String? first;
  final String? last;

  /// 画像中のキーワード。
  final String? words;

  bool get isEmpty => first == null && last == null && words == null;

  /// Pythonに送る、日付の範囲。
  Map<String, Object?> get period => {'first': first, 'last': last};

  @override
  bool operator ==(Object other) =>
      other is SearchCondition && other.first == first && other.last == last && other.words == words;

  @override
  int get hashCode => Object.hash(first, last, words);
}

/// 日付を 2026-12-25 の形で表す。
String dayText(DateTime day) =>
    '${'${day.year}'.padLeft(4, '0')}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')}';

final _day = RegExp(r'^(\d{4})(?:[-/.](\d{1,2})[-/.](\d{1,2})|(\d{2})(\d{2}))$');

/// 手で入力した日付を読む。全角と半角、区切りの「-」「/」「.」、区切りのない8桁を受け付ける。
/// 実際にない日付なら null。
DateTime? readDay(String text) {
  final half = String.fromCharCodes([
    for (final char in text.trim().runes) char >= 0xFF01 && char <= 0xFF5E ? char - 0xFEE0 : char,
  ]);
  final match = _day.firstMatch(half);
  if (match == null) {
    return null;
  }
  final (year, month, day) = (int.parse(match[1]!), int.parse(match[2] ?? match[4]!), int.parse(match[3] ?? match[5]!));
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day ? date : null;
}
