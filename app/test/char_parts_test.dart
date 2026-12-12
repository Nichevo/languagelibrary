import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_library/data/char_parts.dart';
import 'package:language_library/data/journey.dart';
import 'package:language_library/data/user_store.dart';
import 'package:language_library/main.dart';
import 'package:language_library/ui/entry_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'logic_test.dart' show loadRealLibrary;

void main() {
  final lib = loadRealLibrary();
  final cp = lib.parts;

  Future<UserStore> fresh() async {
    SharedPreferences.setMockInitialValues({});
    return UserStore.open();
  }

  test('河 is 氵 + 可, filed under 85 water', () {
    final he = cp.chars['河']!;
    expect(he.pieces, ['氵', '可']);
    expect(he.part, 85);
    expect(he.form, '氵');
    final water = cp.parts[85]!;
    expect(water.name, 'water');
    expect(water.main, '水');
    expect(water.pinyin, 'shuǐ');
  });

  test('月 as body part and 月 as moon are different parts', () {
    expect(cp.chars['脸']!.part, 130);
    expect(cp.chars['期']!.part, 74);
  });

  test('groups: big enough, biggest first, every character filed under the part', () async {
    final store = await fresh();
    final groups = cp.meaningGroups(lib.entries, store.shows);
    expect(groups.length, greaterThan(20));
    for (var i = 0; i < groups.length; i++) {
      final g = groups[i];
      expect(g.chars.length, greaterThanOrEqualTo(minPartGroup));
      if (i > 0) expect(g.chars.length, lessThanOrEqualTo(groups[i - 1].chars.length));
      expect(const [1, 2, 3, 4, 5, 6], isNot(contains(g.part!.id)));
      for (final c in g.chars) {
        expect(cp.chars[c]!.part, g.part!.id);
        expect(g.entryFor[c]!.simplified, contains(c));
        expect(store.shows(g.entryFor[c]!), isTrue);
      }
    }
    final water = groups.firstWhere((g) => g.part!.id == 85);
    expect(water.show, '氵');
    expect(water.chars, containsAll(['河', '海', '洗']));
  });

  test('meaning and sound parts are pieces; sound groups rhyme', () async {
    expect(cp.hasLabels, isTrue);
    for (final i in cp.chars.values) {
      if (i.meaning != null) expect(i.pieces, contains(i.meaning));
      if (i.rhymes) expect(i.sound, isNotNull);
    }
    expect(cp.chars['河']!.meaning, '氵');
    expect(cp.chars['河']!.sound, '可');
    final store = await fresh();
    final qing = cp.soundGroups(lib.entries, store.shows).firstWhere((g) => g.key == '青');
    expect(qing.chars, containsAll(['请', '情', '晴', '清']));
    expect(qing.chars, isNot(contains('猜')), reason: 'cāi no longer rhymes with qīng');
  });

  test('the journey can suggest a word for a shared part', () async {
    final store = await fresh();
    await store.toggleStar(lib.entries.firstWhere((e) => e.simplified == '河').id);
    final hai = lib.entries.firstWhere((e) => e.simplified == '湖');
    final s = Connections(lib, store).score(hai);
    expect(s.reasons.any((r) => r.startsWith('shares 氵 water with 河')), isTrue, reason: s.reasons.join(', '));
  });

  testWidgets('Character parts on Learn, a part page and the word page card', (tester) async {
    final store = await fresh();
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(appForTest(lib, store));
    await tester.tap(find.text('Learn'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Character parts'));
    await tester.pumpAndSettle();
    expect(find.textContaining('One part, many characters'), findsWidgets);
    await tester.enterText(find.byType(TextField), '河');
    await tester.pumpAndSettle();
    await tester.tap(find.text('water · shuǐ'));
    await tester.pumpAndSettle();
    expect(find.text('氵 water'), findsOneWidget);
    expect(find.text('A form of 水.'), findsOneWidget);
    expect(find.text('Next to learn'), findsOneWidget);
    await tester.tap(find.textContaining('Star '));
    await tester.pumpAndSettle();
    expect(store.starred, isNotEmpty);

    final he = lib.entries.firstWhere((e) => e.simplified == '河');
    final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
    nav.push(MaterialPageRoute(builder: (_) => EntryScreen(he)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Parts'), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('= 氵 + 可'), findsOneWidget);
    expect(find.textContaining('dictionary part'), findsWidgets);
  });
}
