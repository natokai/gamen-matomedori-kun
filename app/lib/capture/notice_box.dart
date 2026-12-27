import 'package:flutter/material.dart';

import '../watch.dart';
import '../widgets.dart';
import 'capture_model.dart';

/// 今の知らせと、次にできること。知らせがなければ、何も出さない。
class NoticeBox extends StatelessWidget {
  const NoticeBox({super.key, required this.model});

  final CaptureModel model;

  static const _labels = {NoticeAction.openInterrupted: '編集を再開', NoticeAction.close: '閉じる'};

  @override
  Widget build(BuildContext context) => Watch(
    on: model,
    read: () => model.notice,
    builder: (context, notice) => notice == null
        ? const SizedBox()
        : Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 出たときに読み上げるが、操作の場所は奪わない
                Semantics(liveRegion: true, child: Text(notice.text)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final action in notice.actions)
                      ActButton(
                        _labels[action]!,
                        on: model,
                        enabled: () => !model.working,
                        onPressed: () => model.act(action),
                      ),
                  ],
                ),
              ],
            ),
          ),
  );
}
