import 'package:flutter/material.dart';

import 'focus.dart';

const _radius = BorderRadius.all(Radius.circular(8));
const _corner = RoundedRectangleBorder(borderRadius: _radius);

/// 横に並べる、入力の欄、プルダウン、ボタンの高さ。
const rowHeight = 44.0;

/// 入力の欄と横に並べるボタンの形。
const rowButton = ButtonStyle(
  visualDensity: VisualDensity.standard,
  minimumSize: WidgetStatePropertyAll(Size(64, rowHeight)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// 見落とすと困ることを示す、赤い文字の色。どちらの明暗でも、背景との差を4.5:1以上にする（NFR-0008）。
Color warningRed(Brightness brightness) =>
    brightness == Brightness.light ? const Color(0xFFC62828) : const Color(0xFFFF5252);

ThemeData themeOf(Brightness brightness, {bool highContrast = false}) {
  final colors = highContrast
      ? (brightness == Brightness.light ? const ColorScheme.highContrastLight() : const ColorScheme.highContrastDark())
      : ColorScheme.fromSeed(
          seedColor: const Color(0xFF1A5FB4),
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        );
  return ThemeData(
    colorScheme: colors,
    fontFamily: 'Yu Gothic UI',
    fontFamilyFallback: const ['Meiryo UI', 'Meiryo'],
    filledButtonTheme: FilledButtonThemeData(style: _button(onAccent: true)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: _button()),
    textButtonTheme: TextButtonThemeData(style: _button()),
    iconButtonTheme: IconButtonThemeData(style: _button(width: 44)),
    inputDecorationTheme: const InputDecorationThemeData(
      isDense: true,
      border: OutlineInputBorder(borderRadius: _radius),
      suffixIconConstraints: BoxConstraints(minWidth: rowHeight, minHeight: rowHeight),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      textStyle: TextStyle(color: colors.onInverseSurface, fontSize: 13),
      decoration: BoxDecoration(color: colors.inverseSurface, borderRadius: BorderRadius.circular(4)),
    ),
  );
}

ButtonStyle _button({bool onAccent = false, double width = 64}) => ButtonStyle(
  shape: const WidgetStatePropertyAll(_corner),
  minimumSize: WidgetStatePropertyAll(Size(width, 44)),
  backgroundBuilder: (_, states, child) =>
      FocusRing(focused: states.contains(WidgetState.focused), onAccent: onAccent, child: child ?? const SizedBox()),
  // ボタンの名前は、コピーする文字列に混ぜない（FR-0116）
  foregroundBuilder: (_, _, child) => SelectionContainer.disabled(child: child ?? const SizedBox()),
);
