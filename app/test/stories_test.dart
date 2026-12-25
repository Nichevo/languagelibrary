import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_library/audio/speaker.dart';
import 'package:language_library/data/library.dart';
import 'package:language_library/data/stories.dart';
import 'package:language_library/data/user_store.dart';
import 'package:language_library/device/device.dart';
import 'package:language_library/models/entry.dart';
import 'package:language_library/ui/common.dart';
import 'package:language_library/ui/reader_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Stories loadStories() =>
    Stories.fromJson(jsonDecode(File('assets/data/stories.json').readAsStringSync()) as Map<String, dynamic>);

Library loadLibrary() =>
    Library.fromJson(jsonDecode(File('assets/data/library.json').readAsStringSync()) as Map<String, dynamic>);

void main() {
  final stories = loadStories();
  final lib = loadLibrary();

  test('every story word links to the library or has a meaning', () {
    expect(stories.stories.length, greaterThan(50));
    for (final s in stories.stories) {
      expect(s.pages, isNotEmpty, reason: s.id);
      for (final p in s.pages) {
        for (final u in p) {
          expect(u.english.trim(), isNotEmpty, reason: '${s.id} has a sentence with no English');
          for (final sent in u.sentences) {
            for (final w in sent.where((w) => w.isWord)) {
              if (w.entryId != null) {
                expect(lib.byId[w.entryId], isNotNull, reason: '${s.id} ${w.text}');
              } else {
                expect(stories.glossary[w.text], isNotNull, reason: '${s.id} ${w.text}');
              }
            }
          }
        }
      }
    }
  });

  test('share of words you have counts repeats and skips names', () {
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    final friend = s.words.firstWhere((w) => w.text == '母鸡').entryId!;
    final share = s.shareIn({friend});
    expect(share, greaterThan(0));
    expect(share, lessThan(0.1));
    expect(s.words.any((w) => w.name), isFalse);
  });

  Future<UserStore> pump(WidgetTester tester, Widget home, {bool phone = true, Speaker? speaker}) async {
    if (phone) {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }
    SharedPreferences.setMockInitialValues({});
    final store = await UserStore.open();
    await tester.pumpWidget(AppScope(
      library: lib,
      store: store,
      speaker: speaker ?? Speaker(lib),
      device: NoDevice(),
      child: MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('the shelf lists stories and opens one', (tester) async {
    await pump(tester, StoryShelfScreen(stories: stories));
    expect(find.text('Best for you'), findsOneWidget);
    final first = stories.stories.first;
    await tester.tap(find.text('Easiest first'));
    await tester.pumpAndSettle();
    expect(find.text(first.titleText), findsOneWidget);
    await tester.tap(find.text(first.titleText));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.text('¶ 1 of ${first.pages.length}'), findsOneWidget);
  });

  testWidgets('tapping a word shows its meaning and adds it to your words', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    final store = await pump(tester, StoryReaderScreen(story: s, stories: stories));
    expect(find.text('Hen and Eagle'), findsOneWidget);
    await tester.tap(find.text('母鸡').first);
    await tester.pumpAndSettle();
    expect(find.text(lib.byId[s.words.firstWhere((w) => w.text == '母鸡').entryId]!.gloss), findsOneWidget);
    await tester.tap(find.text('Add to my words'));
    await tester.pumpAndSettle();
    expect(store.isStarred(s.words.firstWhere((w) => w.text == '母鸡').entryId!), isTrue);
    expect(find.text('In your words'), findsWidgets);
  });

  testWidgets('a word outside the library shows its CC-CEDICT meaning', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    await pump(tester, StoryReaderScreen(story: s, stories: stories));
    final w = s.words.firstWhere((w) => w.entryId == null && !w.name);
    await tester.tap(find.text(w.text).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('meaning from CC-CEDICT'), findsOneWidget);
    expect(find.text(stories.glossary[w.text]!.meaning), findsOneWidget);
    expect(find.text('Add to my words'), findsNothing);
  });

  testWidgets('the whole story is on one scrolling page', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0007');
    await pump(tester, StoryReaderScreen(story: s, stories: stories));
    for (var p = 1; p <= s.pages.length; p++) {
      expect(find.text('¶ $p'), findsOneWidget);
    }
    expect(find.byType(PageView), findsNothing);
  });

  testWidgets('a wide screen shows the story in one centred column', (tester) async {
    tester.view.physicalSize = const Size(1800, 2100);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    await pump(tester, StoryReaderScreen(story: s, stories: stories), phone: false);
    expect(find.text('¶ 1'), findsOneWidget);
    expect(find.text('¶ ${s.pages.length}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the speed button steps through three speeds and is remembered', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    await pump(tester, StoryReaderScreen(story: s, stories: stories));
    await tester.tap(find.text('Speed: Normal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speed: Slow'));
    await tester.pumpAndSettle();
    expect(find.text('Speed: Very slow'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('read.speed'), 2);
  });

  testWidgets('words on the story-finished sheet can be heard again', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0007');
    final speaker = _QuietSpeaker(lib);
    await pump(tester, StoryReaderScreen(story: s, stories: stories), speaker: speaker);
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Story finished'), findsOneWidget);
    final hear = find.byIcon(Icons.volume_up);
    expect(hear, findsWidgets);
    await tester.tap(hear.first);
    await tester.pumpAndSettle();
    expect(speaker.played, hasLength(1));
  });

  testWidgets('pinyin and English can be switched off', (tester) async {
    final s = stories.stories.firstWhere((s) => s.id == '0158');
    await pump(tester, StoryReaderScreen(story: s, stories: stories));
    final english = s.pages[0][0].english;
    expect(find.text(english), findsOneWidget);
    expect(find.text('mǔjī'), findsWidgets);
    await tester.tap(find.text('English'));
    await tester.tap(find.text('Pinyin'));
    await tester.pumpAndSettle();
    expect(find.text(english), findsNothing);
    expect(find.text('mǔjī'), findsNothing);
  });
}

/// A speaker that reads instantly and remembers what it was asked to play.
class _QuietSpeaker extends Speaker {
  _QuietSpeaker(super.library);

  final played = <String>[];

  @override
  Future<void> speakTracked(String text, {double rate = 0.45, void Function(int start, int end)? onWord}) async {}

  @override
  Future<void> play(Entry e, {required bool female, bool slow = false}) async => played.add(e.id);

  @override
  Future<void> stop() async {}
}
