import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/entry.dart';

// Character parts: the pieces a character is drawn with, the dictionary part
// (radical) it is filed under, and, where two sources agree, which piece gives
// the meaning and which gives the sound. Made by tools/char_parts.py from
// Unicode, CC-CEDICT, Make Me a Hanzi and Wiktionary; nothing here is ours
// except which parts get a group (see [CharParts.meaningGroups]).

/// A dictionary part (radical), such as 氵 water.
class Part {
  const Part(this.id, this.show, this.main, this.pinyin, this.name, this.meanings, this.forms, this.formNotes);

  /// The Kangxi radical number (85 for water).
  final int id;

  /// The form most library characters use (氵), and the full character (水).
  final String show, main;
  final String pinyin;

  /// Unicode's English name for the radical.
  final String name;

  /// CC-CEDICT's meanings of the full character.
  final List<String> meanings;
  final List<String> forms;

  /// CC-CEDICT's note on each other form ("water" radical in Chinese characters).
  final Map<String, String> formNotes;

  factory Part.fromJson(int id, Map<String, dynamic> j) => Part(
        id,
        j['show'] as String,
        j['main'] as String,
        j['pinyin'] as String? ?? '',
        j['name'] as String,
        [for (final m in (j['meanings'] as List?) ?? const []) m as String],
        [for (final f in (j['forms'] as List?) ?? const []) f as String],
        {for (final MapEntry(:key, :value) in ((j['formNotes'] as Map?) ?? const {}).entries) key as String: value as String},
      );
}

/// What one character is made of.
class CharInfo {
  const CharInfo({this.pieces = const [], this.part, this.form, this.meaning, this.sound, this.rhymes = false});

  /// The pieces it is drawn with, in reading order (河: 氵, 可).
  final List<String> pieces;

  /// Its dictionary part, when that is one of its pieces (85 for 河), and the
  /// form of it the character uses (氵).
  final int? part;
  final String? form;

  /// The piece that gives the meaning and the piece that gives the sound, only
  /// where Make Me a Hanzi and Wiktionary agree.
  final String? meaning, sound;

  /// Whether it still rhymes with its sound piece today (情 qíng, 青 qīng):
  /// only those join the sound piece's group.
  final bool rhymes;

  factory CharInfo.fromJson(Map<String, dynamic> j) => CharInfo(
        pieces: [for (final p in (j['in'] as List?) ?? const []) p as String],
        part: j['p'] as int?,
        form: j['f'] as String?,
        meaning: j['s'] as String?,
        sound: j['ph'] as String?,
        rhymes: j['rh'] == 1,
      );
}

/// Characters that share a piece, with the library word to open for each.
class PartGroup {
  PartGroup(this.key, this.chars, this.entryFor, {this.part});

  /// The part (a radical number) or, for a sound group, the sound piece.
  final String key;
  final Part? part;

  /// Characters, easiest first.
  final List<String> chars;

  /// The word to open for each character: the character on its own when the
  /// library has it, otherwise the easiest word that uses it.
  final Map<String, Entry> entryFor;

  String get show => part?.show ?? key;
  List<Entry> get entries => [for (final c in chars) entryFor[c]!];
}

/// The fewest characters a part needs to get a group.
const minPartGroup = 3;

class CharParts {
  CharParts(this.parts, this.chars);

  final Map<int, Part> parts;
  final Map<String, CharInfo> chars;

  static final empty = CharParts(const {}, const {});

  factory CharParts.fromJson(Map<String, dynamic> j) => CharParts(
        {
          for (final MapEntry(:key, :value) in (j['parts'] as Map).entries)
            int.parse(key as String): Part.fromJson(int.parse(key), value as Map<String, dynamic>),
        },
        {
          for (final MapEntry(:key, :value) in (j['chars'] as Map).entries)
            key as String: CharInfo.fromJson(value as Map<String, dynamic>),
        },
      );

  static Future<CharParts> load([AssetBundle? bundle]) async {
    try {
      final text = await (bundle ?? rootBundle).loadString('assets/data/char_parts.json');
      return CharParts.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (_) {
      return empty;
    }
  }

  bool get isEmpty => chars.isEmpty;

  /// Whether the meaning and sound labels are in (they need Wiktionary).
  late final bool hasLabels = chars.values.any((c) => c.meaning != null || c.sound != null);

  /// The part [c] is filed under, when it is one of its pieces.
  Part? partOf(String c) => parts[chars[c]?.part];

  /// Whether [c]'s dictionary part is also its meaning piece (both sources agree).
  bool partGivesMeaning(String c) {
    final i = chars[c];
    return i != null && i.part != null && i.meaning != null && (i.meaning == i.form || i.meaning == c);
  }

  /// The characters that belong to a part's group: every character filed under
  /// it once the labels are in only those where it gives the meaning.
  bool inGroup(String c) {
    final i = chars[c];
    if (i?.part == null) return false;
    return !hasLabels || partGivesMeaning(c) || c == parts[i!.part]?.main;
  }

  /// For each character in the shown library words, the word to open for it.
  Map<String, Entry> _entries(List<Entry> entries, bool Function(Entry) shows) {
    final single = <String, Entry>{};
    final within = <String, Entry>{};
    // Library order is commonest first within a level.
    final order = <Entry, int>{};
    int rank(Entry e) => (e.hsk ?? 9) * 1000000 + order[e]!;
    for (final (i, e) in entries.indexed) {
      order[e] = i;
      if (e.isSentence || !shows(e)) continue;
      if (e.simplified.runes.length == 1) {
        final old = single[e.simplified];
        if (old == null || rank(e) < rank(old)) single[e.simplified] = e;
        continue;
      }
      for (final c in e.simplified.runes.map(String.fromCharCode)) {
        if (!chars.containsKey(c)) continue;
        final old = within[c];
        if (old == null || rank(e) < rank(old) || (rank(e) == rank(old) && e.simplified.length < old.simplified.length)) {
          within[c] = e;
        }
      }
    }
    return {...within, ...single};
  }

  List<PartGroup> _grouped(Map<String, List<String>> by, Map<String, Entry> entryFor, Part? Function(String) partFor,
      List<Entry> entries) {
    final order = {for (final (i, e) in entries.indexed) e.id: i};
    int rank(String c) {
      final e = entryFor[c]!;
      // Characters on their own first, then by level and library order.
      return (e.simplified == c ? 0 : 1) * 100000000 + (e.hsk ?? 9) * 1000000 + order[e.id]!;
    }

    final out = <PartGroup>[
      for (final MapEntry(key: k, value: cs) in by.entries)
        if (cs.length >= minPartGroup)
          PartGroup(k, cs..sort((a, b) => rank(a).compareTo(rank(b))), {for (final c in cs) c: entryFor[c]!},
              part: partFor(k)),
    ]..sort((a, b) {
        final s = b.chars.length.compareTo(a.chars.length);
        return s != 0 ? s : a.key.compareTo(b.key);
      });
    return out;
  }

  /// Parts and the characters filed under them, biggest first. Only words
  /// switched on in Settings ([shows]) count. Our rule: a group needs
  /// [minPartGroup] characters.
  List<PartGroup> meaningGroups(List<Entry> entries, bool Function(Entry) shows) {
    final entryFor = _entries(entries, shows);
    final by = <String, List<String>>{};
    for (final c in entryFor.keys) {
      if (inGroup(c)) (by['${chars[c]!.part}'] ??= []).add(c);
    }
    return _grouped(by, entryFor, (k) => parts[int.parse(k)], entries);
  }

  /// Sound pieces and the characters that still rhyme with them (青: 请 情 晴 清).
  List<PartGroup> soundGroups(List<Entry> entries, bool Function(Entry) shows) {
    final entryFor = _entries(entries, shows);
    final by = <String, List<String>>{};
    for (final c in entryFor.keys) {
      if (chars[c] case CharInfo(sound: final s?, rhymes: true)) (by[s] ??= []).add(c);
    }
    return _grouped(by, entryFor, (_) => null, entries);
  }
}
