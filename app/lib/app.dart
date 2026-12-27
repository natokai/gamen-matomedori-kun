import 'dart:async';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'appearance.dart';
import 'binder.dart';
import 'capture/capture_bar.dart';
import 'capture/capture_model.dart';
import 'capture/capture_view.dart';
import 'caution/caution_view.dart';
import 'edit/edit_model.dart';
import 'edit/edit_view.dart';
import 'focus.dart';
import 'history/history_model.dart';
import 'history/history_view.dart';
import 'japanese.dart';
import 'library/library_model.dart';
import 'library/library_view.dart';
import 'manual/manual_model.dart';
import 'manual/manual_view.dart';
import 'settings/settings_view.dart';
import 'sidebar.dart';
import 'theme.dart';
import 'watch.dart';
import 'zoom.dart';

class BinderApp extends StatelessWidget {
  BinderApp({super.key, required this.binder}) : _shell = _Shell(binder: binder);

  final Binder binder;
  final Widget _shell;

  static final _light = themeOf(Brightness.light);
  static final _dark = themeOf(Brightness.dark);
  static final _contrastLight = themeOf(Brightness.light, highContrast: true);
  static final _contrastDark = themeOf(Brightness.dark, highContrast: true);

  @override
  Widget build(BuildContext context) {
    // Windowsのコントラスト テーマを使っているときは、そちらの明暗に従う（NFR-0010）
    final contrast = MediaQuery.highContrastOf(context);
    return Watch(
      on: binder.settings,
      read: () => contrast ? ThemeMode.system : themeModeOf(binder.settings.value.appearance),
      builder: (_, mode) => MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: _light,
        darkTheme: _dark,
        highContrastTheme: _contrastLight,
        highContrastDarkTheme: _contrastDark,
        themeMode: mode,
        localizationsDelegates: const [Japanese.delegate],
        themeAnimationStyle: AnimationStyle.noAnimation,
        scrollBehavior: CtrlWheel.scroll,
        builder: (_, child) => KeyUse(
          child: _WindowFrame(
            binder: binder,
            child: Zoom(binder: binder, child: child!),
          ),
        ),
        home: _shell,
      ),
    );
  }
}

/// 題名の帯の明暗を、画面の明暗に合わせる。
class _WindowFrame extends StatefulWidget {
  const _WindowFrame({required this.binder, required this.child});

  final Binder binder;
  final Widget child;

  @override
  State<_WindowFrame> createState() => _WindowFrameState();
}

class _WindowFrameState extends State<_WindowFrame> {
  bool? _dark;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (dark != _dark) {
      _dark = dark;
      unawaited(widget.binder.native.showDarkFrame(dark: dark));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// サイドバーと、画面の切り替え。撮影中は、小さな操作バーだけにする。
class _Shell extends StatefulWidget {
  const _Shell({required this.binder});

  final Binder binder;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  late final CaptureModel _capture;
  late final LibraryModel _library;
  late final HistoryModel _history;
  late final ManualModel _manual;
  late final AppLifecycleListener _lifecycle;
  EditModel? _edit;

  /// 一度開いた画面。隠しておき、戻ったときに作り直さない。
  final _pages = <Screen, Widget>{};
  late Widget _sidebar;

  Binder get binder => widget.binder;

  @override
  void initState() {
    super.initState();
    _capture = CaptureModel(binder);
    _library = LibraryModel(binder);
    _history = HistoryModel(binder);
    _manual = ManualModel(binder.trail);
    binder.screen.addListener(_onScreen);
    _lifecycle = AppLifecycleListener(onExitRequested: _onExit);
    unawaited(binder.native.showEditor(binder.savedWindow));
    _pages[binder.screen.value] = _pageOf(binder.screen.value);
    _sidebar = _makeSidebar();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    binder.screen.removeListener(_onScreen);
    _edit?.dispose();
    _manual.dispose();
    _history.dispose();
    _library.dispose();
    _capture.dispose();
    super.dispose();
  }

  void _onScreen() => setState(() {
    final screen = binder.screen.value;
    if (_edit != null || screen == Screen.edit) {
      _pages.remove(Screen.edit);
      _edit?.dispose();
      _edit = screen == Screen.edit ? EditModel(binder, binder.opened!) : null;
      _sidebar = _makeSidebar();
    }
    _pages.putIfAbsent(screen, () => _pageOf(screen));
  });

  /// 画面を移っても作り直さないよう、編集を始めるか終えるまで、同じものを使う。
  Widget _makeSidebar() => Watch(
    on: Listenable.merge([_capture, _edit]),
    read: () => _capture.working || _edit?.export == ExportState.running,
    builder: (_, busy) => Sidebar(binder: binder, onGo: busy ? null : _go),
  );

  Widget _pageOf(Screen screen) => switch (screen) {
    Screen.capture => CaptureView(model: _capture),
    Screen.library => LibraryView(model: _library),
    Screen.history => HistoryView(model: _history),
    Screen.settings => SettingsView(binder: binder),
    Screen.manual => ManualView(model: _manual),
    Screen.caution => const CautionView(),
    Screen.edit => EditView(binder: binder, model: _edit!, onBack: _leaveEdit),
  };

  /// 撮影中に閉じたら「完了」と同じ。編集中なら、送り終えてから閉じる。
  Future<AppExitResponse> _onExit() async {
    if (_capture.isCapturing || _capture.isWaiting) {
      await _capture.finish();
      return AppExitResponse.cancel;
    }
    await _edit?.save();
    await binder.saveWindow();
    await binder.client.close();
    return AppExitResponse.exit;
  }

  /// 編集中なら、変更を送り終えてから移る。
  void _go(Screen screen) => _edit == null ? binder.screen.value = screen : unawaited(_edit!.close(screen));

  /// 編集での「戻る」。拡大していれば一覧に、そうでなければ、開く前の画面に戻る。
  void _leaveEdit() {
    final edit = _edit!;
    if (edit.viewing) {
      final number = edit.order[edit.current.value];
      // 編集を開き直した後にも使うので、そのとき開いているものを見る
      binder.trail.leave(Screen.edit, () async {
        final index = _edit!.order.indexOf(number);
        if (index >= 0) {
          _edit!.view(index);
        }
      });
      edit.stopViewing();
    } else if (edit.canLeave) {
      final before = binder.beforeEdit;
      binder.trail.leave(before, () => before == Screen.history ? _history.open(edit.id) : _capture.open(edit.id));
      unawaited(edit.close());
    }
  }

  /// マウスの「戻る」と「進む」（FR-0115）。操作バーと、確認の窓を出している間は届かない。
  void _onPointer(PointerDownEvent event) {
    final screen = binder.screen.value;
    if (event.buttons & kBackMouseButton != 0) {
      if (screen == Screen.library) {
        _library.back();
      } else if (screen == Screen.manual) {
        _manual.back();
      } else if (screen == Screen.edit) {
        _leaveEdit();
      }
    } else if (event.buttons & kForwardMouseButton != 0) {
      if (!_capture.working && !_library.working && !_history.working) {
        unawaited(binder.trail.forward(screen));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Watch(
    on: _capture,
    read: () => _capture.shape,
    builder: (_, shape) => switch (shape) {
      WindowShape.bar => CaptureBar(model: _capture),
      WindowShape.opening => BarRuler(model: _capture),
      WindowShape.closing => const Scaffold(),
      WindowShape.page => Listener(
        onPointerDown: _onPointer,
        child: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sidebar,
              const VerticalDivider(width: 1),
              Expanded(
                child: FocusTraversalGroup(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final MapEntry(key: screen, value: page) in _pages.entries)
                        _Page(key: ValueKey(screen), shown: screen == binder.screen.value, child: page),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    },
  );
}

/// 隠している間は、描かず、操作も受けない。戻ったら、操作していたところから続けられる。
class _Page extends StatefulWidget {
  const _Page({super.key, required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode? _last;

  @override
  void didUpdateWidget(_Page old) {
    super.didUpdateWidget(old);
    if (old.shown && !widget.shown) {
      _last = _node.hasFocus ? FocusManager.instance.primaryFocus : null;
    } else if (!old.shown && widget.shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restore());
    }
  }

  void _restore() {
    // サイドバーで移ってきたなら、サイドバーから続ける
    final now = FocusManager.instance.primaryFocus;
    if ((now == null || now is FocusScopeNode) && _last?.context != null) {
      _last!.requestFocus();
    }
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !widget.shown,
    child: ExcludeFocus(
      excluding: !widget.shown,
      child: Focus(focusNode: _node, child: widget.child),
    ),
  );
}
