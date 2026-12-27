import 'package:flutter/foundation.dart';

import '../binder.dart';
import '../engine_client.dart';
import '../record_table.dart';
import '../search_condition.dart';
import '../worker.dart';

/// 保存先にある、1回の書き出し。
@immutable
class SavedFolder {
  const SavedFolder(this.name, this.count, this.cover, {required this.hasPdf});

  factory SavedFolder.fromJson(Map<String, Object?> json) => SavedFolder(
    json['name']! as String,
    json['count']! as int,
    json['cover'] as String?,
    hasPdf: json['pdf']! as bool,
  );

  final String name;
  final int count;

  /// 一覧に出す画像。PDFだけが残っていれば null。
  final String? cover;
  final bool hasPdf;

  String get title => titleOf(name);

  @override
  bool operator ==(Object other) =>
      other is SavedFolder &&
      other.name == name &&
      other.count == count &&
      other.cover == cover &&
      other.hasPdf == hasPdf;

  @override
  int get hashCode => Object.hash(name, count, cover, hasPdf);
}

/// 保存先にある1枚。
@immutable
class Picture {
  const Picture(this.folder, this.file, {this.lines = const []});

  factory Picture.fromJson(Map<String, Object?> json) => Picture(
    json['folder']! as String,
    json['image']! as String,
    lines: (json['lines']! as List<Object?>).cast<String>(),
  );

  final String folder;
  final String file;

  /// キーワードが見つかった行。キーワードで検索したものでなければ、空。
  final List<String> lines;

  ImagePlace get place => ImagePlace('saved', folder, file);

  @override
  bool operator ==(Object other) =>
      other is Picture && other.folder == folder && other.file == file && listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hash(folder, file, Object.hashAll(lines));
}

/// 閲覧の画面の状態。ほかの画面へ移っても、見ていたところを覚えておく。
class LibraryModel extends Worker {
  LibraryModel(Binder binder) : super(binder, Screen.library);

  String root = '';
  List<SavedFolder>? folders;

  /// 保存先の一覧を、表で出すか。画像で出すか。
  final asTable = ValueNotifier(true);
  final order = ValueNotifier(RecordOrder.newest);

  /// 保存先の一覧の中で、操作しているもの。
  final folder = ValueNotifier(0);

  /// 開いている書き出し。
  SavedFolder? opened;

  /// キーワードが見つかった画像。画像の並びで、キーワードを使って検索していなければ null。
  List<Picture>? hits;

  /// 大きく見られる画像。開いている書き出しの中のものか、hits。
  List<Picture> pictures = const [];
  final current = ValueNotifier(0);
  bool viewing = false;

  /// 戻った後に呼ぶ。押したものがなくなるので、画面が、操作しているところを移す。
  VoidCallback? onBack;

  /// 絞り込む前の、保存先の一覧の件数。
  int _all = 0;

  @override
  int? get count => hits?.length ?? folders?.length;

  @override
  int? get total => hits == null ? _all : null;

  /// 表か画像の並びに替える。キーワードを使っているときは、出すものが変わるので読み直す。
  void showAsTable({required bool table}) {
    asTable.value = table;
    if (asked.words != null) {
      refresh();
    }
  }

  /// キーワードを使うと、表では当てはまる書き出しを、画像の並びでは当てはまる画像を出す。
  @override
  Future<void> load(SearchCondition wanted) => switch (wanted.words) {
    final String words when !asTable.value => _loadHits(wanted, words),
    _ => _loadFolders(wanted),
  };

  Future<void> _loadFolders(SearchCondition wanted) async {
    final before = root;
    try {
      final reply = await binder.client.send('list_saved', {'query': wanted.words, ...wanted.period});
      root = reply['folder']! as String;
      _all = reply['total']! as int;
      searchedTooEarly = reply['left'] != 0;
      folders = Worker.readList(folders, reply['saved'], SavedFolder.fromJson);
    } on Object {
      folders = null;
      closeFolder();
      rethrow;
    }
    folder.value = folder.value.clamp(0, folders!.isEmpty ? 0 : folders!.length - 1);
    if (wanted != condition || before != root || !folders!.contains(opened)) {
      closeFolder();
    }
  }

  Future<void> _loadHits(SearchCondition wanted, String words) async {
    final reply = await binder.client.send('search', {'query': words, ...wanted.period});
    final found = Worker.readList(hits, reply['hits'], Picture.fromJson);
    final at = wanted == condition && found.isNotEmpty ? current.value.clamp(0, found.length - 1) : null;
    final watching = viewing && at != null;
    closeFolder();
    root = reply['folder']! as String;
    searchedTooEarly = reply['left'] != 0;
    hits = pictures = found;
    current.value = at ?? 0;
    viewing = watching;
  }

  Future<void> openFolder(SavedFolder folder) => run('open_saved', () async {
    binder.trail.clear();
    final Map<String, Object?> reply;
    try {
      reply = await binder.client.send('open_saved', {'saved': folder.name});
    } on EngineFailure {
      await reload(); // なくなったものを、一覧に出し続けない
      rethrow;
    }
    final images = (reply['images']! as List<Object?>).cast<String>();
    closeFolder();
    opened = folder;
    pictures = [for (final image in images) Picture(folder.name, image)];
  });

  /// 保存先の一覧に戻る。
  void closeFolder() {
    opened = null;
    hits = null;
    pictures = const [];
    current.value = 0;
    viewing = false;
    notifyListeners();
  }

  void view(int index) {
    binder.trail.clear();
    current.value = index;
    viewing = true;
    notifyListeners();
  }

  /// 左上の「←」、Esc、マウスの「戻る」。拡大から画像の並びへ、書き出しの中から一覧へ戻る。
  void back() {
    if (viewing) {
      final picture = pictures[current.value];
      binder.trail.leave(Screen.library, () async {
        final index = pictures.indexOf(picture);
        if (index >= 0) {
          view(index);
        }
      });
      viewing = false;
      notifyListeners();
    } else if (opened case final SavedFolder folder) {
      binder.trail.leave(Screen.library, () => openFolder(folder));
      closeFolder();
    } else {
      return;
    }
    onBack?.call();
  }

  Future<void> delete(SavedFolder folder) => run('delete_saved', () async {
    binder.trail.clear();
    await binder.client.send('delete_saved', {'saved': folder.name});
    message = '${folder.title}の正式版をごみ箱に移動しました。';
    await reload();
  });

  Future<void> showInExplorer(String folder) => run('open_folder', () async {
    if (!await binder.native.openFolder(folder)) {
      throw EngineFailure('folder_not_opened', {'folder': folder});
    }
  });

  String folderOf(String name) => '$root\\$name';
  String imageOf(String name, String image) => '${folderOf(name)}\\画像\\$image';

  @override
  void dispose() {
    asTable.dispose();
    order.dispose();
    folder.dispose();
    current.dispose();
    super.dispose();
  }
}
