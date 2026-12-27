import 'package:flutter/material.dart';

/// 削除してよいかを確かめる。削除すると決めたら true を返す。
/// 動きを減らす設定のときは、動かさずに出す。
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String target,
  required String detail,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    barrierLabel: 'キャンセル',
    animationStyle: MediaQuery.disableAnimationsOf(context) ? AnimationStyle.noAnimation : null,
    builder: (_) => _DeleteDialog(title: title, target: target, detail: detail),
  );
  return answer ?? false;
}

class _DeleteDialog extends StatelessWidget {
  const _DeleteDialog({required this.title, required this.target, required this.detail});

  final String title;
  final String target;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      title: Text(title, style: text.titleLarge),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(target, style: text.titleMedium),
            const SizedBox(height: 12),
            Text(detail),
          ],
        ),
      ),
      actions: [
        OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
        FilledButton(
          style: ButtonStyle(
            backgroundColor: WidgetStatePropertyAll(colors.error),
            foregroundColor: WidgetStatePropertyAll(colors.onError),
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('削除'),
        ),
      ],
    );
  }
}
