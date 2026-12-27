import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/engine_client.dart';

import 'fakes.dart';

void main() {
  final samples = File('../protocol/samples.jsonl').readAsLinesSync().map((l) => jsonDecode(l) as Json).toList();

  EngineClient clientOf(List<FakeEngine> engines, {EngineTiming timing = const EngineTiming()}) {
    var next = 0;
    return EngineClient(start: () async => engines[next++], timing: timing);
  }

  testWidgets('見本と同じ形で送り、見本の返事と知らせを読める', (tester) async {
    final engine = FakeEngine(
      (c) => c['cmd'] == 'pause' ? ({...samples.firstWhere((s) => s['ok'] == false)}..remove('id')) : ok,
    );
    final client = clientOf([engine]);
    await client.launch();
    for (final sample in samples.where((s) => s.containsKey('cmd') && s['cmd'] != 'hello' && s['cmd'] != 'pause')) {
      await client.send(sample['cmd']! as String, sample['args']! as Json);
      expect({...engine.written.last}..remove('id'), {...sample}..remove('id'));
    }
    await expectLater(
      client.send('pause'),
      throwsA(
        isA<EngineFailure>().having((f) => f.name, 'name', 'disk_full').having((f) => f.detail, 'detail', {
          'saved': 12,
        }),
      ),
    );

    final events = <Json>[];
    client.events.listen((e) => events.add({'event': e.name, 'data': e.data}));
    final expected = samples.where((s) => s.containsKey('event')).toList();
    expected.forEach(engine.say);
    await tester.pump();
    expect(events, [
      for (final s in expected) {...s}..remove('v'),
    ]);
    await client.close();
  });

  testWidgets('返事の順番が入れ替わっても、番号で取り違えない', (tester) async {
    final engine = FakeEngine((c) => c['cmd'] == 'hello' ? ok : null);
    final client = clientOf([engine]);
    await client.launch();
    final first = client.send('start');
    final second = client.send('snap');
    final ids = [for (final c in engine.written.skip(1)) c['id']];
    engine.say({
      'v': 1,
      'id': ids[1],
      'ok': true,
      'data': {'n': 2},
    });
    engine.say({
      'v': 1,
      'id': ids[0],
      'ok': true,
      'data': {'n': 1},
    });
    expect(await first, {'n': 1});
    expect(await second, {'n': 2});
    await client.close();
  });

  testWidgets('最初の返事は60秒まで待ち、遅くても起動し直さない', (tester) async {
    final slow = FakeEngine((_) => null);
    final client = clientOf([slow, FakeEngine(answerAll)]);
    unawaited(client.launch());
    await tester.pump(const Duration(seconds: 59));
    expect(client.status, EngineStatus.preparing);
    slow.say({'v': 1, 'id': slow.written.single['id'], ...ok});
    await tester.pump();
    expect(client.status, EngineStatus.ready);
    expect(slow.killed, isFalse);
    await client.close();
  });

  testWidgets('60秒を過ぎたら起動し直し、3回続けてだめなら知らせる', (tester) async {
    final engines = [for (var i = 0; i < 3; i++) FakeEngine((_) => null)];
    final client = clientOf(engines);
    unawaited(client.launch());
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 61));
      expect(client.status, EngineStatus.preparing);
    }
    await tester.pump(const Duration(seconds: 61));
    expect(client.status, EngineStatus.unavailable);
    expect(engines.every((e) => e.killed), isTrue);
    await client.close();
  });

  testWidgets('固まったら、15秒待って起動し直す', (tester) async {
    final stuck = FakeEngine((c) => c['cmd'] == 'hello' ? ok : null);
    final client = clientOf([stuck, FakeEngine(answerAll)]);
    await client.launch();
    final waiting = expectLater(
      client.send('start'),
      throwsA(isA<EngineFailure>().having((f) => f.name, 'name', 'engine_stopped')),
    );
    await tester.pump(const Duration(seconds: 6));
    expect(stuck.killed, isFalse);
    await tester.pump(const Duration(seconds: 15));
    await waiting;
    expect(stuck.killed, isTrue);
    expect(client.status, EngineStatus.ready);
    await client.close();
  });

  testWidgets('落ちたら起動し直す。1分続けて動けば、落ちた回数を数え直す', (tester) async {
    final engines = [for (var i = 0; i < 5; i++) FakeEngine(answerAll)];
    final client = clientOf(engines);
    await client.launch();
    for (var i = 0; i < 2; i++) {
      engines[i].crash();
      await tester.pump();
      await tester.pump();
      expect(client.status, EngineStatus.ready);
    }
    for (var i = 0; i < 13; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    engines[2].crash();
    await tester.pump();
    await tester.pump();
    expect(client.status, EngineStatus.ready);
    await client.close();
  });

  testWidgets('読めない行は捨てずに知らせる', (tester) async {
    final engine = FakeEngine(answerAll);
    final client = clientOf([engine]);
    await client.launch();
    final names = <Object?>[];
    client.events.listen((e) => names.add(e.data['error']));
    engine.say('壊れた行');
    engine.say({'v': 9, 'event': 'state', 'data': <String, Object?>{}});
    await tester.pump();
    expect(names, ['internal_error', 'internal_error']);
    await client.close();
  });
}
