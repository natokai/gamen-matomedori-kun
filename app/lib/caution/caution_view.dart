import 'package:flutter/material.dart';

import '../explained.dart';
import '../widgets.dart';

/// 注意事項の画面（FR-0118）。
class CautionView extends StatelessWidget {
  const CautionView({super.key});

  static const _cautions = [
    ('映り込み', '撮影範囲に映ったものは、メール、通知なども含めて保存されます。共有する前に、内容を確認してください。'),
    ('利用規約', '撮影を禁止しているアプリ、サービス、コンテンツは、撮影しないでください。'),
    ('講義と配信', '撮影が禁止されている場合があります。主催者の決まりに従ってください。'),
    ('著作権', '画像やPDFの共有は、著作権法の「私的使用」に当たらないことがあります。必要に応じて、権利者の許諾を得てください。'),
    ('コピー防止', '回避しないでください。私的な利用でも、著作権法上の問題になることがあります。'),
  ];

  @override
  Widget build(BuildContext context) => const ScrollPage(
    title: '注意事項',
    children: [Panel(child: ExplainedList(_cautions))],
  );
}
