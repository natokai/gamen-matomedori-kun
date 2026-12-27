import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app.dart';
import 'appearance.dart';
import 'binder.dart';
import 'engine_client.dart';
import 'log.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final log = AppLog();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    log.record('flutter', details.exception);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, _) {
    log.record('dart', error);
    return true;
  };
  final home = homeOf(args);
  final client = EngineClient(
    start: () => startBundledEngine(home: home),
    onRecord: log.record,
  );
  final look = savedLook(home ?? '${Platform.environment['USERPROFILE']}\\ScreenCaptureBinder');
  final binder = Binder(client: client, look: look, onRecord: log.record);
  binder.status.addListener(() {
    if (binder.workspace.isNotEmpty) {
      log.open(binder.workspace);
    }
  });
  unawaited(client.launch());
  runApp(BinderApp(binder: binder));
}

/// `--home=フォルダ` は、確認のときだけ使う。指定がなければ、決まった場所を使う（DSN-0044）。
String? homeOf(List<String> args) {
  const option = '--home=';
  for (final arg in args) {
    if (arg.startsWith(option)) {
      return arg.substring(option.length);
    }
  }
  return null;
}
