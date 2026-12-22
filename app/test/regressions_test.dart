import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:language_library/audio/speaker.dart';
import 'package:language_library/data/journey.dart';
import 'package:language_library/data/library.dart';
import 'package:language_library/data/user_store.dart';
import 'package:language_library/data/week_score.dart';
import 'package:language_library/data/week_steps.dart';
import 'package:language_library/data/widget_feed.dart';
import 'package:language_library/device/device.dart';
import 'package:language_library/main.dart';
import 'package:language_library/models/entry.dart';
import 'package:language_library/models/journey_week.dart';
import 'package:language_library/speech/pitch.dart';
import 'package:language_library/speech/recognizer.dart';
import 'package:language_library/speech/speech_service.dart';
import 'package:language_library/srs/scheduler.dart';
import 'package:language_library/sync/dropbox_sync.dart';
import 'package:language_library/ui/common.dart';
import 'package:language_library/ui/conversation_screen.dart';
import 'package:language_library/ui/drill_screen.dart';
import 'package:language_library/ui/journey_screens.dart';
import 'package:language_library/ui/pairs_practice.dart';
import 'package:language_library/ui/say_it_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'logic_test.dart' show loadRealLibrary;
import 'conversations_test.dart' show loadLibraryWithConversations;

/// Bugs found by reading through the whole app in December 2026, each pinned
/// by a test.
void main() {
  final lib = loadRealLibrary();
  final words = [for (final e in lib.entries.where((e) => e.hsk == 1 && !e.isSentence).skip(40).take(6)) e.id];
  final talkLib = loadLibraryWithConversations();
  const spent = Duration(seconds: 3);

  Future<UserStore> fresh() async {
    SharedPreferences.setMockInitialValues({});
    return UserStore.open();
  }

  JourneyWeek week(DateTime start, List<String> ids, {String title = 'Test week', HeldCheck? held, String? feel}) => JourneyWeek(
      start: start, path: 'topics', title: title, why: '', words: [...ids], skill: 'speak', held: held, feel: feel);

  Map<String, dynamic> dataOf(UserStore s) => UserStore.backupData(s.exportBackup(DateTime(2026, 12, 1)));

  group('sync', () {
    test('a week check done on one device survives the other starting a new week first', () async {
      final phone = await fresh(), ipad = await fresh();
      final last = DateTime(2026, 11, 16), now = DateTime(2026, 11, 23);
      await phone.startWeek(week(last, words));
      await ipad.mergeFrom(dataOf(phone));
      // Sunday, on the iPad only: the check, how it felt, a caught-up day.
      await saveCheck(ipad, ipad.weeks.single, {for (final w in words) w: true}, DateTime(2026, 11, 22, 10));
      await ipad.setWeekFeel(last, 'right');
      await ipad.setCaughtUp(last, [1]);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // Monday, the phone opens and starts the new week before it has synced.
      await phone.startWeek(week(now, words, title: 'New week'));
      await phone.mergeFrom(dataOf(ipad));
      await ipad.mergeFrom(dataOf(phone));
      for (final s in [phone, ipad]) {
        expect(s.weeks.map((w) => w.start), [last, now]);
        expect(s.weeks.first.held?.sunday, hasLength(words.length));
        expect(s.weeks.first.feel, 'right');
        expect(s.weeks.first.caughtUp, [1]);
      }
    });
  });

  testWidgets('a week already started on the other device is used, not planned again', (tester) async {
    final start = mondayOf(DateTime.now());
    final ipad = await fresh();
    await ipad.setJourneyOn(true);
    await ipad.startWeek(week(start, words, title: 'Started on the iPad'));
    final file = ipad.exportBackup(DateTime.now());
    SharedPreferences.setMockInitialValues({'dropbox_v1': '{"refresh": "RT"}'});
    final phone = await UserStore.open();
    await phone.setJourneyOn(true);
    final sync = DropboxSync(await SharedPreferences.getInstance(), client: MockClient((req) async {
      // Takes a moment, like a real connection.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return switch (req.url.path) {
        '/oauth2/token' => http.Response('{"access_token": "AT", "expires_in": 14400}', 200),
        '/2/files/download' => http.Response.bytes(utf8.encode(file), 200, headers: {'dropbox-api-result': '{"rev": "1"}'}),
        _ => http.Response('{}', 200),
      };
    }));
    await tester.pumpWidget(appForTest(lib, phone, sync: sync));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(sync.lastError, isNull);
    expect(phone.weeks.map((w) => w.title), ['Started on the iPad']);
  });

  testWidgets('a finished week\'s recap lists the week that really started first', (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await fresh();
    final start = mondayOf(DateTime.now());
    final before = DateTime(start.year, start.month, start.day - 7);
    await store.setJourneyOn(true);
    await store.startWeek(week(before, words));
    await ensureWeek(lib, store, DateTime.now());
    final current = store.weekAt(DateTime.now())!;
    await tester.pumpWidget(AppScope(
        library: lib,
        store: store,
        speaker: Speaker(lib),
        device: NoDevice(),
        child: MaterialApp(home: RecapScreen(week: store.weeks.first, finished: true))));
    await tester.pumpAndSettle();
    final titles = [
      for (final t in tester.widgetList<ListTile>(find.byType(ListTile))) (t.title as Text?)?.data,
    ];
    expect(titles.indexOf('Test week, again') + 1, titles.indexOf(current.title));
    // Tapping it keeps it.
    await tester.tap(find.text(current.title));
    await tester.pumpAndSettle();
    expect(identical(store.weekAt(DateTime.now()), current), isTrue);
  });

  group('week plans', () {
    test('a slipped word answered right today stays in today\'s steps', () async {
      final store = await fresh();
      final monday = DateTime(2026, 11, 16), friday = DateTime(2026, 11, 20, 9);
      final slipped = lib.entries.firstWhere((e) => e.hsk == 2 && !e.isSentence).id;
      final old = week(DateTime(2026, 10, 12), [slipped],
          held: HeldCheck(kinds: {slipped: 'meaning'}, back: {slipped: false}, backAt: DateTime(2026, 11, 15)));
      store.weeks.addAll([old, week(monday, words)]);
      await store.logAnswer(Rating.good, spent, DateTime(2026, 11, 18), method: 'meaning', id: slipped);
      final before = daySteps(store, store.weeks.last, 4, friday)!;
      expect(before.map((s) => s.ids), contains(contains(slipped)));
      await store.logAnswer(Rating.good, spent, friday, method: 'meaning', id: slipped);
      expect(daySteps(store, store.weeks.last, 4, friday)!.map((s) => s.kind), before.map((s) => s.kind));
    });

    test('a first Say it try counts once in how the week went', () async {
      final store = await fresh();
      final at = DateTime(2026, 11, 17, 9);
      // What the Say it screen logs for one first try and one more.
      await store.logSpeakTry(words[0], false, at);
      await store.logAnswer(Rating.again, spent, at, method: 'speak', id: words[0]);
      await store.logSpeakTry(words[0], true, at);
      expect(methodResults(store, week(DateTime(2026, 11, 16), words), atLeast: 1), [('speak', 1, 2)]);
    });
  });

  group('flashcards', () {
    const sched = Scheduler();
    test('going over a card early on the same day does not push it months away', () {
      final now = DateTime(2026, 11, 16, 9);
      CardState? c;
      for (var i = 0; i < 6; i++) {
        c = sched.review(c, Rating.good, now.add(Duration(minutes: i)));
      }
      expect(c!.intervalDays, 1);
      expect(CardStatus.of(c), CardStatus.learning);
    });

    test('a card answered part way through its gap keeps at least that gap', () {
      final now = DateTime(2026, 11, 16, 9);
      final c = CardState(reps: 4, intervalDays: 30, ease: 2.5, due: DateTime(2026, 12, 6));
      final next = sched.review(c, Rating.good, now);
      // 10 of 30 days waited.
      expect(next.intervalDays, 30);
      expect(sched.review(c, Rating.good, DateTime(2026, 12, 6)).intervalDays, 75, reason: 'on time grows as before');
      expect(sched.review(c, Rating.again, now).intervalDays, 0);
    });
  });

  group('questions with one right answer', () {
    Entry w(String hz) => lib.entries.firstWhere((e) => e.simplified == hz && !e.isSentence);

    test('no other option shares a meaning with the answer', () {
      final target = w('仅'), pool = [w('光'), w('猫'), w('狗'), w('书'), w('仅')];
      for (var i = 0; i < 20; i++) {
        final got = distractors(target, pool, 3, Random(i)).map((e) => e.simplified).toSet();
        expect(got, {'猫', '狗', '书'});
      }
    });

    test('an opposite question never offers a second right opposite', () async {
      final store = await fresh();
      final tall = w('高');
      final answers = {
        for (final p in lib.opposites)
          if (p.a.id == tall.id) p.b.id else if (p.b.id == tall.id) p.a.id,
      };
      expect(answers.length, greaterThan(1));
      final (one, two) = (lib.byId[answers.first]!, lib.byId[answers.last]!);
      expect(lib.alsoOpposite(tall, one, two), isTrue);
      expect(lib.alsoOpposite(tall, one, w('猫')), isFalse);
      for (var i = 0; i < 40; i++) {
        for (final q in pairsSession(lib, (_) => true, Random(i), count: 400).whereType<OppositeItem>()) {
          if (q.word.id == tall.id) expect(q.options.where((o) => answers.contains(o.id)), hasLength(1));
        }
        for (final q in quizQuestions(lib, store, Random(i), kind: QuizKind.opposite, count: 400)) {
          if (q['id'] == tall.id) {
            final right = {for (final id in answers) lib.byId[id]!.simplified};
            expect((q['opts'] as List).where(right.contains), hasLength(1));
          }
        }
      }
    });
  });

  group('speaking', () {
    Future<UserStore> pump(WidgetTester tester, Widget screen, {Library? library}) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = await fresh();
      await tester.pumpWidget(AppScope(
          library: library ?? lib, store: store, speaker: Speaker(lib), device: NoDevice(), child: MaterialApp(home: screen)));
      await tester.pump(const Duration(milliseconds: 300));
      return store;
    }

    Future<void> hold(WidgetTester tester) async {
      final g = await tester.startGesture(tester.getCenter(find.byIcon(Icons.mic)));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
      await g.up();
      await tester.pump();
      await tester.pump();
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    testWidgets('Say it: moving on while it checks never marks the next word', (tester) async {
      final checker = _SlowChecker();
      final a = lib.byId[words[0]]!, b = lib.byId[words[1]]!;
      final store = await pump(tester, SayItScreen(entries: [a, b], recorder: _FakeRecorder(), checker: checker));
      await hold(tester);
      await tester.tap(find.text('Skip'), warnIfMissed: false);
      await tester.pump();
      checker.done.complete(SpeechResult(Transcript(a.simplified, null), PitchTrack(const [])));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(store.speakTries.where((t) => t.id == b.id), isEmpty);
    });

    testWidgets('Conversations: carrying on while it checks shows no error', (tester) async {
      final checker = _SlowChecker();
      final scene = talkLib.conversations.scenes.first;
      await pump(
          tester,
          ConversationScreen(
              scene: scene, youStart: true, recorder: _FakeRecorder(), checker: checker, autoPlay: false),
          library: talkLib);
      await hold(tester);
      await tester.tap(find.text('Skip saying it'), warnIfMissed: false);
      await tester.pump();
      checker.done.complete(SpeechResult(Transcript('好', null), PitchTrack(const [])));
      await settle(tester);
      expect(find.textContaining('Null check'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short word the recogniser never hears does not leave the step unfinished', (tester) async {
      final one = lib.entries.firstWhere((e) => e.hsk == 1 && !e.isSentence && e.syllables.length == 1);
      final tried = <String>[];
      final checker = _SlowChecker()..done.complete(SpeechResult(const Transcript('', null), PitchTrack(const [])));
      final store = await pump(
          tester,
          SayItScreen(
              entries: [one], carryOn: true, recorder: _FakeRecorder(), checker: checker, onTried: tried.add));
      await hold(tester);
      await settle(tester);
      expect(store.speakTries, isEmpty, reason: 'still not counted against you');
      expect(tried, [one.id]);
      final now = DateTime.now();
      final w = week(mondayOf(now), [one.id]);
      final step = DayStep(StepKind.sayIt, [one.id]);
      expect(stepComplete(store, w, 0, 3, step, now), isFalse);
      await store.markStepDone(stepKey(w, 0, 3, now), one.id);
      expect(stepComplete(store, w, 0, 3, step, now), isTrue);
    });
  });
}

class _FakeRecorder implements Recorder {
  @override
  Future<bool> allowed() async => true;
  @override
  Future<void> start() async {}
  @override
  Future<String?> stop() async => '/tmp/x.wav';
  @override
  Future<void> dispose() async {}
}

/// Answers only when told to, like a slow phone.
class _SlowChecker implements SpeechChecker {
  final done = Completer<SpeechResult>();
  @override
  Future<SpeechResult> analyse(String wavPath) => done.future;
}
