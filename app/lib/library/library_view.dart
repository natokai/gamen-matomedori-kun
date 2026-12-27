import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../binder.dart';
import '../delete_dialog.dart';
import '../picture_text.dart';
import '../record_table.dart';
import '../search_page.dart';
import '../viewer.dart';
import '../watch.dart';
import '../widgets.dart';
import 'library_model.dart';

/// 閲覧の画面。保存先にあるものを見て、画像の中の文字を検索する（FR-0082、FR-0100）。
class LibraryView extends StatefulWidget {
  const LibraryView({super.key, required this.model});

  final LibraryModel model;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  final _grid = FocusNode(debugLabel: '一覧');
  final _header = FocusNode();

  LibraryModel get model => widget.model;
  Binder get binder => model.binder;

  @override
  void initState() {
    super.initState();
    model.onBack = _focusList;
  }

  @override
  void dispose() {
    model.onBack = null;
    _grid.dispose();
    _header.dispose();
    super.dispose();
  }

  /// 押したものがなくなるので、操作しているところを、出ている一覧に移す。
  void _focusList() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final next = _grid.parent == null ? _header : _grid;
    if (mounted && next.parent != null) {
      next.requestFocus();
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Watch(
      on: model,
      read: () => (model.viewing, model.opened),
      builder: (_, shown) => switch (shown) {
        (true, _) => _viewer(),
        (_, final SavedFolder folder) => _pictures(folder),
        _ => _list(),
      },
    ),
  );

  Widget _viewer() => Watch(
    on: Listenable.merge([model, model.current]),
    read: () => (model.pictures, model.current.value),
    builder: (_, shown) {
      final (pictures, index) = shown;
      final picture = pictures[index];
      final found = model.hits != null;
      return PictureViewer(
        path: model.imageOf(picture.folder, picture.file),
        title: found ? _titleOf(picture) : titleOf(picture.folder),
        index: index,
        count: pictures.length,
        onIndex: (next) => model.current.value = next,
        onClose: model.back,
        text: PictureText(binder: binder, image: picture.place),
        actions: found ? _folderLink(model.folderOf(picture.folder)) : null,
        message: WorkerMessage(model: model),
      );
    },
  );

  /// 撮った日時と番号。
  String _titleOf(Picture picture) => '${titleOf(picture.folder)}　${picture.place.number}枚目';

  Widget _folderLink(String folder) =>
      LinkText('保存先：$folder', onOpen: () => model.showInExplorer(folder), copyable: true);

  Widget _pdfLink(SavedFolder folder) =>
      PdfLink(title: folder.title, onOpen: folder.hasPdf ? () => model.openPdf(model.root, folder.name) : null);

  Widget _list() => SearchPage(
    title: '閲覧',
    model: model,
    child: Watch(
      on: model,
      read: () => (model.hits, model.folders, model.message == null, model.condition),
      builder: (_, _) => switch ((model.hits, model.folders)) {
        ([], _) => _tools(const PageLine([Text('条件に一致する画像はありません。')])),
        (final List<Picture> hits, _) => _tools(Expanded(child: _hits(hits))),
        (_, []) => _tools(
          PageLine([Text(model.condition.isEmpty ? '保存データはありません。撮影データは「撮影履歴」で確認できます。' : '条件に一致する保存データはありません。')]),
        ),
        (_, final List<SavedFolder> folders) => _tools(Expanded(child: _folders(folders))),
        _ => model.message == null ? const PageLine([Text('読み込み中です。')]) : const SizedBox(),
      },
    ),
  );

  Widget _tools(Widget content) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageLine([_layoutChoice(), _folderLink(model.root)]),
      content,
    ],
  );

  Widget _hits(List<Picture> hits) => PictureGrid(
    key: ObjectKey(hits),
    count: hits.length,
    current: model.current,
    onOpen: model.view,
    focusNode: _grid,
    autofocus: false,
    captionLines: 3,
    tile: (index, _, marked) {
      final hit = hits[index];
      return PictureTile(
        path: model.imageOf(hit.folder, hit.file),
        caption: '${_titleOf(hit)}\n${hit.lines.join('／')}',
        lines: 3,
        current: marked,
        onOpen: () => model.view(index),
      );
    },
  );

  /// キーワードを使っているときは、画像の並びに替えても、見つかった画像が届くまで表のままにする。
  Widget _folders(List<SavedFolder> folders) => Watch(
    on: model.asTable,
    read: () => model.asTable.value || model.condition.words != null,
    builder: (_, asTable) => asTable ? _folderTable(folders) : _folderGrid(folders),
  );

  /// 一覧を、画像で出すか、表で出すか。
  Widget _layoutChoice() => Watch(
    on: model.asTable,
    read: () => model.asTable.value,
    builder: (_, asTable) => SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: true, icon: Icon(Icons.table_rows_outlined), label: Text('一覧')),
        ButtonSegment(value: false, icon: Icon(Icons.grid_view), label: Text('画像')),
      ],
      selected: {asTable},
      onSelectionChanged: (value) => model.showAsTable(table: value.first),
    ),
  );

  Widget _folderGrid(List<SavedFolder> folders) => PictureGrid(
    key: ValueKey(model.root),
    count: folders.length,
    current: model.folder,
    onOpen: (index) => model.openFolder(folders[index]),
    focusNode: _grid,
    autofocus: false,
    captionLines: 3,
    moreKeys: (_) => {const SingleActivator(LogicalKeyboardKey.delete): () => _delete(folders[model.folder.value])},
    tile: (index, _, marked) => _folderTile(index, folders[index], marked),
  );

  Widget _folderTable(List<SavedFolder> folders) => RecordTable<SavedFolder>(
    columns: recordColumns(
      idOf: (folder) => folder.name,
      hasPdf: (folder) => folder.hasPdf,
      link: _pdfLink,
      countOf: (folder) => folder.count,
    ),
    records: folders,
    order: model.order,
    idOf: (folder) => folder.name,
    headerFocus: _header,
    actions: (folder) => Watch(
      on: model,
      read: () => model.working,
      builder: (_, working) => RecordActions(
        children: [
          OutlinedButton(
            onPressed: working || folder.count == 0 ? null : () => model.openFolder(folder),
            child: Text('画像を表示', semanticsLabel: '${folder.title}の画像を表示'),
          ),
          OutlinedButton(
            onPressed: working ? null : () => _delete(folder),
            child: Text('削除', semanticsLabel: '${folder.title}を削除'),
          ),
        ],
      ),
    ),
  );

  Future<void> _delete(SavedFolder folder) async {
    final agreed = await confirmDelete(
      context,
      title: '正式版の削除',
      target: '${folder.title}　${folder.count}枚',
      detail: '正式版のPDFと画像を、フォルダごとごみ箱に移動します。撮影履歴の撮影データは削除されません。',
    );
    if (!agreed) {
      return;
    }
    await model.delete(folder);
    _focusList();
  }

  Widget _folderTile(int index, SavedFolder folder, bool marked) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: _deletable(
          folder,
          PictureTile(
            path: folder.cover == null ? null : model.imageOf(folder.name, folder.cover!),
            caption: '${folder.title}　${folder.count}枚',
            lines: 1,
            current: marked,
            onOpen: () {
              model.folder.value = index;
              model.openFolder(folder);
            },
          ),
        ),
      ),
      _pdfLink(folder),
    ],
  );

  /// 画像の右上の隅に、削除の操作を重ねる。
  Widget _deletable(SavedFolder folder, Widget tile) => Stack(
    fit: StackFit.expand,
    children: [
      tile,
      Positioned(
        top: 12,
        right: 12,
        child: IconButton(
          icon: const Icon(Icons.delete_outline, size: 20),
          tooltip: '${folder.title}を削除',
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size.square(32)),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: WidgetStatePropertyAll(Theme.of(context).colorScheme.surface),
          ),
          onPressed: () => _delete(folder),
        ),
      ),
    ],
  );

  /// 1回の書き出しの中の画像。編集の画面と同じ形にする。
  Widget _pictures(SavedFolder folder) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): model.back},
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CopyArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ToolBar([
                GoBack(onPressed: model.back),
                Text('${folder.title}　${folder.count}枚', style: Theme.of(context).textTheme.titleMedium),
                _pdfLink(folder),
                _folderLink(model.folderOf(folder.name)),
              ]),
              WorkerMessage(model: model),
            ],
          ),
        ),
        Expanded(
          child: PictureGrid(
            count: model.pictures.length,
            current: model.current,
            onOpen: (index) => model.pictures.isEmpty ? null : model.view(index),
            focusNode: _grid,
            captionLines: 1,
            tile: (index, _, marked) => PictureTile(
              path: model.imageOf(folder.name, model.pictures[index].file),
              caption: '${index + 1}',
              label: '${index + 1}枚目',
              lines: 1,
              current: marked,
              onOpen: () => model.view(index),
            ),
          ),
        ),
      ],
    ),
  );
}
