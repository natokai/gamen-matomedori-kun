import 'package:flutter/material.dart';

import '../binder.dart';
import '../watch.dart';
import '../widgets.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.binder});

  final Binder binder;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  String? _message;

  Binder get binder => widget.binder;

  Future<void> _pickFolder() async {
    try {
      final folder = await binder.native.pickFolder();
      if (folder != null) {
        await _changeFolder(folder);
      }
    } on Object catch (error) {
      _tell(explain(error, binder.record, 'pick_folder'));
    }
  }

  Future<void> _changeFolder(String? folder) async {
    try {
      await binder.changeSettings({'export_folder': folder});
      _tell(null);
    } on Object catch (error) {
      _tell(explain(error, binder.record, 'settings'));
    }
  }

  void _tell(String? message) {
    if (mounted) {
      setState(() => _message = message);
    }
  }

  @override
  Widget build(BuildContext context) => ScrollPage(
    title: '設定',
    children: [
      if (_message case final String message)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Semantics(liveRegion: true, child: Text(message)),
        ),
      Panel(title: 'PDFと画像の保存先', child: _folder()),
    ],
  );

  Widget _folder() => Watch(
    on: binder.settings,
    read: () => (binder.settings.value.exportFolder, binder.settings.value.defaultExportFolder),
    builder: (context, folders) {
      final (chosen, initial) = folders;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(chosen ?? initial),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(onPressed: _pickFolder, child: const Text('保存先を変更')),
              if (chosen != null) OutlinedButton(onPressed: () => _changeFolder(null), child: const Text('既定の保存先に戻す')),
            ],
          ),
        ],
      );
    },
  );
}
