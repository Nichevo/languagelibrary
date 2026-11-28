import 'package:flutter_test/flutter_test.dart';
import 'package:language_library/data/adapt.dart';
import 'package:language_library/data/daily.dart';
import 'package:language_library/data/journey.dart';
import 'package:language_library/data/user_store.dart';
import 'package:language_library/data/week_score.dart';
import 'package:language_library/data/week_steps.dart';
import 'package:language_library/models/journey_week.dart';
import 'package:language_library/srs/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'logic_test.dart' show loadRealLibrary;

void main() {
  final lib = loadRealLibrary();
  final monday = DateTime(2026, 11, 16);
  final words = [for (final e in lib.entries.where((e) => e.hsk == 1 && !e.isSentence).skip(40).take(12)) e.id];
  DateTime on(int day, [int hour = 9]) => DateTime(2026, 11, 16 + day, hour);

  JourneyWeek weekOf(List<String> ids, {String path = 'topics', DateTime? start}) => JourneyWeek(
        start: start ?? monday,
        path: path,
        title: 'Food',
        why: 'For the tests',
        words: [...ids],
        skill: 'order',
        topic: 'food',
      );

  Future<UserStore> fresh() async {
    SharedPreferences.setMockInitialValues({});
    final store = await UserStore.open();
    await store.setJourneyOn(true);
    return store;
  }

  Future<void> answer(UserStore store, String id, String method, bool right, DateTime at) =>
      store.logAnswer(right ? Rating.good : Rating.again, const Duration(seconds: 3), at, method: method, id: id);

  test('new journeys start at 10 words a week', () async {
    final store = await fresh();
    expect(store.journeyPace, 10);
    expect(store.lighterAsked, isFalse);
    await store.answerLighter(true);
    expect(store.lighterAsked, isTrue);
    expect(store.paceSetAt, isNotNull);
  });

  test('missed days: days with nothing on the week\'s words, less those caught up', () async {
    final store = await fresh();
    final week = weekOf(words);
    await store.startWeek(week);
    await answer(store, words[0], 'meaning', true, on(0));
    // Thursday: Tuesday and Wednesday were missed.
    expect(missedDays(store, week, on(3)), [1, 2]);
    expect(needsCatchUp(store, week, on(3)), isTrue);
    expect(missedALot(store, week, on(3)), isFalse);
    // Practice on another word doesn't count for the week.
    await answer(store, 'nothing-here', 'meaning', true, on(1));
    expect(missedDays(store, week, on(3)), [1, 2]);
    // Nothing is missed on Monday.
    expect(missedDays(store, week, on(0)), isEmpty);
    // Saturday with only Mon done: a lot missed.
    expect(missedALot(store, week, on(5)), isTrue);
    // Review weeks have nothing to catch up on.
    expect(needsCatchUp(store, weekOf(words, path: 'review'), on(3)), isFalse);
  });

  test('a missed skill day alone needs no catch-up', () async {
    final store = await fresh();
    final week = weekOf(words);
    await store.startWeek(week);
    for (final d in [0, 1, 2]) {
      await answer(store, words[d], 'meaning', true, on(d));
    }
    expect(missedDays(store, week, on(4)), [3]);
    expect(needsCatchUp(store, week, on(4)), isFalse);
  });

  test('catch-up steps: meet the unmet words, one short mix of easy questions, due cards', () async {
    final store = await fresh();
    final week = weekOf(words);
    await store.startWeek(week);
    // Monday done: its six words met. Tuesday's six never met.
    for (final id in words.take(6)) {
      await answer(store, id, 'meaning', true, on(0));
    }
    await answer(store, words[2], 'listen', false, on(0));
    await answer(store, words[2], 'listen', false, on(0, 10));
    final steps = catchUpSteps(store, week, on(3));
    expect(steps.map((s) => s.kind), [StepKind.meet, StepKind.mixed, StepKind.dueCards]);
    expect(steps[0].ids, words.sublist(6));
    expect(steps[1].ids.length, catchUpWords);
    expect(steps[1].ids.take(6), words.sublist(6), reason: 'words just met come first');
    expect(steps[1].ids, contains(words[2]), reason: 'then the most missed');
    // No typing or speaking in a catch-up.
    expect(steps.any((s) => s.kind == StepKind.type || s.kind == StepKind.sayIt), isFalse);

    // Doing the steps today doesn't change them.
    await answer(store, words[7], 'meaning', true, on(3));
    expect(catchUpSteps(store, week, on(3, 12))[0].ids, words.sublist(6));

    // Marked caught up: the note goes, and the days stay made up.
    await store.setCaughtUp(week.start, missedDays(store, week, on(3)));
    expect(store.weeks.single.caughtUp, [1, 2]);
    expect(missedDays(store, store.weeks.single, on(4)), isEmpty);
    expect(needsCatchUp(store, store.weeks.single, on(4)), isFalse);
  });

  test('skip, carry on hides the note for the day', () async {
    final store = await fresh();
    await store.startWeek(weekOf(words));
    await store.skipCatchUp(monday, dayKey(on(3)));
    final week = store.weeks.single;
    expect(needsCatchUp(store, week, on(3)), isFalse);
    expect(needsCatchUp(store, week, on(4)), isTrue);
  });

  test('a week saved with its catch-up and repeat survives a round trip', () {
    final w = JourneyWeek(
      start: DateTime(2026, 11, 23),
      path: 'topics',
      title: 'Food, again',
      why: '',
      words: ['a'],
      skill: 'order',
      repeatOf: monday,
      caughtUp: [1, 2],
      catchUpSkipped: '2026-11-26',
    );
    final back = JourneyWeek.fromJson(w.toJson());
    expect(back.repeatOf, monday);
    expect(back.caughtUp, [1, 2]);
    expect(back.catchUpSkipped, '2026-11-26');
    expect(back.firstStart, monday);
    expect(JourneyWeek.fromJson(weekOf(words).toJson()).isRepeat, isFalse);
  });

  test('repeat the week: same words, nothing adjusted, path turn not used up', () async {
    final store = await fresh();
    await store.setJourneyPath('connections', false);
    final week = weekOf(words);
    await store.startWeek(week.copyWith(adapt: () => const WeekAdapt(pace: 12, types: {'meaning': 1})));
    // A week with lots wrong, which would usually mean fewer words.
    for (final id in words) {
      for (var i = 0; i < 3; i++) {
        await answer(store, id, 'meaning', false, on(0));
      }
    }
    final pathBefore = nextPath(store);
    final next = DateTime(2026, 11, 23);
    final again = repeatWeek(lib, store, store.weeks.single, next);
    expect(again.words, words);
    expect(again.title, 'Food, again');
    expect(again.repeatOf, monday);
    expect(again.adapt!.pace, 12, reason: 'a repeat changes nothing');
    expect(again.adapt!.types, {'meaning': 1});
    expect(adaptFor(store, next)!.pace, lessThan(12), reason: 'a usual week would have gone down');

    await store.setNextWeek(again);
    expect(repeatsNext(store, store.weeks.single), isTrue);
    expect(isRepeated(store, store.weeks.single), isTrue);
    await ensureWeek(lib, store, DateTime(2026, 11, 24, 9));
    expect(store.weeks.length, 2);
    expect(store.weeks.last.isRepeat, isTrue);
    expect(store.weeks.last.adapt!.pace, 12);
    expect(nextPath(store), pathBefore, reason: 'the repeat doesn\'t take a turn');
    // Repeating a repeat keeps the first week's start.
    expect(repeatWeek(lib, store, store.weeks.last, DateTime(2026, 11, 30)).repeatOf, monday);
    expect(repeatWeek(lib, store, store.weeks.last, DateTime(2026, 11, 30)).title, 'Food, again');
  });

  test('repeat the week shares one week check, at the end of the repeat', () async {
    final store = await fresh();
    final week = weekOf(words.take(4).toList());
    await store.startWeek(week);
    await answer(store, words[0], 'meaning', true, on(0));
    await answer(store, words[1], 'listen', false, on(0));
    final sunday = on(6);
    expect(canCheck(week, sunday, store), isTrue);

    final again = repeatWeek(lib, store, week, DateTime(2026, 11, 23));
    await store.setNextWeek(again);
    expect(canCheck(week, sunday, store), isFalse, reason: 'moves to the end of the repeat');
    await ensureWeek(lib, store, DateTime(2026, 11, 23, 9));
    final repeat = store.weeks.last;
    await answer(store, words[2], 'meaning', true, DateTime(2026, 11, 23, 9));
    final secondSunday = DateTime(2026, 11, 29, 9);
    expect(canCheck(store.weeks.first, secondSunday, store), isFalse);
    expect(canCheck(repeat, secondSunday, store), isTrue);
    // "Just met" answers come from the first week too.
    final h = heldFor(store, repeat);
    expect(h.first[words[0]], isTrue);
    expect(h.first[words[1]], isFalse);
    expect(h.first[words[2]], isTrue);
    // The first week gets no check-back of its own.
    expect(canCheckBack(store, store.weeks.first, DateTime(2026, 12, 27, 9)), isFalse);
  });

  test('a repeat has no check when the first week\'s was already taken', () async {
    final store = await fresh();
    final week = weekOf(words.take(4).toList());
    await store.startWeek(week);
    await answer(store, words[0], 'meaning', true, on(0));
    await saveCheck(store, store.weeks.single, {words[0]: true}, on(6));
    await store.startWeek(repeatWeek(lib, store, store.weeks.single, DateTime(2026, 11, 23)));
    expect(canCheck(store.weeks.last, DateTime(2026, 11, 29, 9), store), isFalse);
    expect(canCheckBack(store, store.weeks.first, DateTime(2026, 12, 27, 9)), isTrue, reason: 'keeps its own check-back');
  });

  test('a thin week suggests repeating', () async {
    final store = await fresh();
    final week = weekOf(words);
    await store.startWeek(week);
    await answer(store, words[0], 'meaning', true, on(0));
    expect(thinWeek(store, week), isTrue);
    for (var d = 0; d < 5; d++) {
      for (final id in words) {
        await answer(store, id, 'meaning', true, on(d));
      }
    }
    expect(thinWeek(store, week), isFalse);
  });
}
