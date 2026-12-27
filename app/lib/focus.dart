import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'watch.dart';

/// 最後の操作がキーだったかを覚える。マウスで押したときに、操作している場所の枠を出さないため（NFR-0007）。
class KeyUse extends StatefulWidget {
  const KeyUse({super.key, required this.child});

  final Widget child;

  static ValueNotifier<bool> of(BuildContext context) => context.getInheritedWidgetOfExactType<_KeyUseScope>()!.byKey;

  @override
  State<KeyUse> createState() => _KeyUseState();
}

class _KeyUseState extends State<KeyUse> {
  /// 場所を動かすか、そこにあるものを使うキー。文字を打つだけでは、枠を出さない。
  static final _keys = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.escape,
  };

  final _byKey = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _byKey.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && _keys.contains(event.logicalKey)) {
      _byKey.value = true;
    }
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      _byKey.value = false;
    }
  }

  @override
  Widget build(BuildContext context) => _KeyUseScope(byKey: _byKey, child: widget.child);
}

class _KeyUseScope extends InheritedWidget {
  const _KeyUseScope({required this.byKey, required super.child});

  final ValueNotifier<bool> byKey;

  @override
  bool updateShouldNotify(_KeyUseScope old) => byKey != old.byKey;
}

/// 今どこを操作しているかを示す枠（NFR-0007）。キーで操作している間だけ出す。
class FocusRing extends StatelessWidget {
  const FocusRing({super.key, required this.focused, required this.child, this.onAccent = false});

  final bool focused;

  /// アクセント色で塗った面の上に出す。同じ色では見えないので、面の内側に文字の色で出す。
  final bool onAccent;
  final Widget child;

  static const width = 2.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final byKey = KeyUse.of(context);
    return Watch(
      on: byKey,
      read: () => focused && byKey.value,
      builder: (context, shown) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: shown
                ? BorderSide(
                    color: onAccent ? colors.onPrimary : colors.primary,
                    width: width,
                    strokeAlign: onAccent ? -4 : BorderSide.strokeAlignInside,
                  )
                : BorderSide.none,
          ),
        ),
        child: child,
      ),
    );
  }
}
