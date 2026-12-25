import 'dart:convert';

import 'package:flutter/services.dart';

/// One word of a story sentence, or a punctuation mark (no [pinyin]).
class StoryWord {
  const StoryWord(this.text, {this.pinyin, this.entryId, this.name = false});

  final String text;

  /// Tone-marked, syllables spaced ('lǎo yīng'); null for punctuation.
  final String? pinyin;

  /// The library entry for this word, when the library has it.
  final String? entryId;

  /// A person's or place's name (阿南西 Anansi), not a word to learn.
  final bool name;

  bool get isWord => pinyin != null;

  /// Pinyin written as one word over the characters ('lǎoyīng').
  String get pinyinJoined => (pinyin ?? '').replaceAll(' ', '');

  factory StoryWord.fromJson(List j) => j.length == 1
      ? StoryWord(j[0] as String)
      : StoryWord(j[0] as String,
          pinyin: j[1] as String, entryId: j.length > 2 ? j[2] as String? : null, name: j.length > 3 && j[3] == 1);
}

/// Chinese sentences with the English that goes under them: one sentence each
/// where the English lines up sentence by sentence, else a whole page.
class StoryUnit {
  const StoryUnit(this.sentences, this.english);
  final List<List<StoryWord>> sentences;
  final String english;
}

/// A picture story from the African Storybook, in Mandarin from the Global
/// African Storybook Project, built by `python3 -m tools.stories`.
class Story {
  const Story({
    required this.id,
    required this.title,
    required this.titleEnglish,
    required this.level,
    required this.wordCount,
    required this.licence,
    required this.original,
    required this.writer,
    required this.illustrator,
    required this.translator,
    required this.pages,
  });

  final String id;
  final List<StoryWord> title;
  final String titleEnglish;

  /// Lowest HSK level covering 85% of its words; 7 means beyond HSK 6.
  final int level;
  final int wordCount;
  final String licence, original, writer, illustrator, translator;

  /// Each page is a paragraph of units.
  final List<List<StoryUnit>> pages;

  String get titleText => title.map((w) => w.text).join();

  /// Every word (not punctuation, not names) in reading order.
  Iterable<StoryWord> get words sync* {
    for (final p in pages) {
      for (final u in p) {
        for (final s in u.sentences) {
          for (final w in s) {
            if (w.isWord && !w.name) yield w;
          }
        }
      }
    }
  }

  /// Share of the story's words (counting repeats) that are in [have].
  double shareIn(Set<String> have) {
    var all = 0, yes = 0;
    for (final w in words) {
      all++;
      if (w.entryId != null && have.contains(w.entryId)) yes++;
    }
    return all == 0 ? 0 : yes / all;
  }

  String get levelLabel => level >= 7 ? 'Beyond HSK 6' : 'About HSK $level';

  String get credit => [
        if (writer.isNotEmpty) 'Text: $writer',
        if (illustrator.isNotEmpty) 'Illustration: $illustrator',
        if (translator.isNotEmpty) 'Translation: $translator',
        licence,
      ].join(' · ');

  factory Story.fromJson(Map<String, dynamic> j) => Story(
        id: j['id'] as String,
        title: [for (final w in j['title'] as List) StoryWord.fromJson(w as List)],
        titleEnglish: j['titleEn'] as String,
        level: j['level'] as int,
        wordCount: j['words'] as int,
        licence: j['licence'] as String,
        original: j['original'] as String,
        writer: j['text'] as String,
        illustrator: j['illustration'] as String,
        translator: j['translation'] as String,
        pages: [
          for (final p in j['pages'] as List)
            [
              for (final u in p as List)
                StoryUnit(
                  [
                    for (final s in u['s'] as List) [for (final w in s as List) StoryWord.fromJson(w as List)]
                  ],
                  u['en'] as String,
                ),
            ],
        ],
      );
}

/// All stories, and pinyin and meanings for story words outside the library
/// (from CC-CEDICT).
class Stories {
  Stories({this.stories = const [], this.glossary = const {}});

  final List<Story> stories;
  final Map<String, ({String pinyin, String meaning})> glossary;

  static final empty = Stories();
  static Stories? _cache;

  factory Stories.fromJson(Map<String, dynamic> j) => Stories(
        stories: [for (final s in j['stories'] as List) Story.fromJson(s as Map<String, dynamic>)],
        glossary: {
          for (final MapEntry(:key, :value) in (j['glossary'] as Map).entries)
            key as String: (pinyin: (value as List)[0] as String, meaning: value[1] as String),
        },
      );

  /// Loaded once, on first use (the file is about half a megabyte).
  static Future<Stories> load([AssetBundle? bundle]) async {
    if (_cache != null && bundle == null) return _cache!;
    try {
      final text = await (bundle ?? rootBundle).loadString('assets/data/stories.json');
      final s = Stories.fromJson(jsonDecode(text) as Map<String, dynamic>);
      if (bundle == null) _cache = s;
      return s;
    } catch (_) {
      return empty;
    }
  }
}
