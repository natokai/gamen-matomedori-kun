import 'dart:math';

import 'package:flutter/material.dart';

import 'appearance.dart';
import 'binder.dart';
import 'engine_client.dart';
import 'watch.dart';
import 'widgets.dart';

/// 窓の題名（windows/runner/main.cpp）と、exeの情報（Runner.rc）にも同じ名前がある。
const appName = '画面まとめ撮りクン';

/// どの画面からでも、ほかの画面へ移れる。下に区切って、注意事項と外観を置く。編集中は、どれも選んでいない。
class Sidebar extends StatelessWidget {
  const Sidebar({super.key, required this.binder, required this.onGo});

  final Binder binder;

  /// 画面を移れないときは null。
  final ValueChanged<Screen>? onGo;

  static const _items = [
    (Screen.capture, '撮影', Icons.screenshot_monitor_outlined),
    (Screen.library, '閲覧', Icons.photo_library_outlined),
    (Screen.history, '撮影履歴', Icons.history),
    (Screen.settings, '設定', Icons.settings_outlined),
    (Screen.manual, 'マニュアル', Icons.menu_book_outlined),
  ];

  @override
  Widget build(BuildContext context) => SizedBox(
    width: min(220 * scaleOf(context), 340),
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: FocusTraversalGroup(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const _AppName(),
                      const SizedBox(height: 16),
                      for (final (screen, label, icon) in _items) _row(screen, label, icon),
                    ],
                  ),
                ),
              ),
              const Divider(height: 17),
              _row(Screen.caution, '注意事項', Icons.warning_amber),
              const SizedBox(height: 12),
              _Appearance(binder: binder),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _row(Screen screen, String label, IconData icon) => Watch(
    on: binder.screen,
    read: () => binder.screen.value == screen,
    builder: (_, selected) =>
        _SideRow(label: label, icon: icon, selected: selected, onPressed: onGo == null ? null : () => onGo!(screen)),
  );
}

class _AppName extends StatelessWidget {
  const _AppName();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
    child: Row(
      children: [
        CustomPaint(size: Size.square(38), painter: _AppIcon()),
        SizedBox(width: 10),
        Expanded(
          child: Text(appName, style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    ),
  );
}

/// アプリのアイコン。docs/icon.svg と同じ図形で、外観を替えても色は変えない。
class _AppIcon extends CustomPainter {
  const _AppIcon();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    void box(double left, double top, double width, double height, double radius, Color color) => canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(left, top, width, height), Radius.circular(radius)),
      Paint()..color = color,
    );
    box(0, 0, 64, 64, 14, const Color(0xFF1A5FB4));
    canvas.drawPath(
      Path()
        ..addPolygon(const [Offset(10, 20), Offset(10, 10), Offset(20, 10)], false)
        ..addPolygon(const [Offset(44, 10), Offset(54, 10), Offset(54, 20)], false)
        ..addPolygon(const [Offset(54, 44), Offset(54, 54), Offset(44, 54)], false)
        ..addPolygon(const [Offset(20, 54), Offset(10, 54), Offset(10, 44)], false),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    box(26, 18, 20, 26, 2, const Color(0xFF8FBDF0));
    box(18, 22, 20, 26, 2, Colors.white);
  }

  @override
  bool shouldRepaint(_AppIcon old) => false;
}

/// サイドバーの1行。行全体を角の丸い面にし、選んでいる行は、明るい面と太い文字で示す。
class _SideRow extends StatelessWidget {
  const _SideRow({required this.label, required this.icon, required this.selected, required this.onPressed});

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final face = colors.brightness == Brightness.light ? colors.surfaceContainerLowest : colors.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          child: TextButton.icon(
            onPressed: onPressed,
            style: ButtonStyle(
              alignment: Alignment.centerLeft,
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
              backgroundColor: selected ? WidgetStatePropertyAll(face) : null,
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled) ? null : colors.onSurface,
              ),
              iconColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled) ? null : colors.primary,
              ),
            ),
            icon: Icon(icon, size: 22),
            label: Text(label, style: TextStyle(fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
          ),
        ),
      ),
    );
  }
}

/// 外観。押すたびに、ダーク、システム、ライトの順に替わる（FR-0112）。
class _Appearance extends StatefulWidget {
  const _Appearance({required this.binder});

  final Binder binder;

  @override
  State<_Appearance> createState() => _AppearanceState();
}

class _AppearanceState extends State<_Appearance> {
  static const _icons = {
    'dark': Icons.dark_mode_outlined,
    'system': Icons.brightness_auto_outlined,
    'light': Icons.light_mode_outlined,
  };

  String? _message;

  Binder get binder => widget.binder;

  /// 次の外観に替える。返事を待つ間に続けて押しても、押した回数だけ進める。
  Future<void> _next() async {
    final names = appearances.keys.toList();
    String? message;
    try {
      await binder.updateSettings((now) => {'appearance': names[(names.indexOf(now.appearance) + 1) % names.length]});
    } on Object catch (error) {
      message = explain(error, binder.record, 'appearance');
    }
    if (mounted && message != _message) {
      setState(() => _message = message);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_message case final String message)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Semantics(liveRegion: true, child: Text(message)),
        ),
      Watch(
        on: Listenable.merge([binder.settings, binder.status]),
        read: () => (binder.settings.value.appearance, binder.status.value == EngineStatus.ready),
        builder: (_, shown) {
          final (now, ready) = shown;
          return _SideRow(
            label: '外観：${appearances[now]}',
            icon: _icons[now]!,
            selected: false,
            onPressed: ready ? _next : null,
          );
        },
      ),
    ],
  );
}
