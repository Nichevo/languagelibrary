import 'package:flutter/material.dart';

import '../data/char_parts.dart';
import '../data/journey.dart' show knownWords;
import '../data/library.dart';
import '../data/user_store.dart';
import '../models/entry.dart';
import 'common.dart';
import 'entry_screen.dart';
import 'entry_tile.dart';
import 'practice_screen.dart';
import 'wide.dart';

/// Characters in the words the learner knows.
Set<String> knownChars(Library lib, UserStore store) => {
      for (final id in knownWords(lib, store)) ...lib.byId[id]!.simplified.runes.map(String.fromCharCode),
    };

/// How a sound piece is read, from the library's own word for it.
String pieceReading(Library lib, String piece) {
  for (final e in lib.entries) {
    if (!e.isSentence && e.simplified == piece) return e.pinyin;
  }
  return '';
}

List<PartGroup> _groups(Library lib, UserStore store, {required bool sound}) => sound
    ? lib.parts.soundGroups(lib.entries, store.shows)
    : lib.parts.meaningGroups(lib.entries, store.shows);

const _sourcesNote = 'Dictionary parts are from Unicode, part meanings from CC-CEDICT, pieces from Make Me a Hanzi. '
    'Meaning and sound parts are shown only where Make Me a Hanzi and Wiktionary agree. '
    'Which parts get a group is ours: three characters or more, never the one-stroke parts (一 丨 丶 丿 乙 亅), '
    'and a sound group only holds characters that still rhyme with the sound part today (CC-CEDICT readings).';

/// Learn > Character parts: parts shared by many characters, biggest first.
class PartsView extends StatefulWidget {
  const PartsView({super.key, this.query = '', this.matching});

  final String query;

  /// Ids of the entries the search matched, or null for no search.
  final Set<String>? matching;

  @override
  State<PartsView> createState() => _PartsViewState();
}

class _PartsViewState extends State<PartsView> {
  bool _sound = false;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final lib = scope.library;
    final store = scope.store;
    final theme = Theme.of(context);
    final sound = _sound && lib.parts.hasLabels;
    final all = _groups(lib, store, sound: sound);
    final known = knownChars(lib, store);
    final m = widget.matching;
    final shown = m == null
        ? all
        : [
            for (final g in all)
              if (widget.query.contains(g.show) ||
                  (g.part?.forms.any(widget.query.contains) ?? false) ||
                  g.part?.name == widget.query.toLowerCase() ||
                  g.entries.any((e) => m.contains(e.id)))
                g,
          ];
    // Learner's parts first: the ones holding characters they know.
    final order = [...shown]..sort((a, b) {
        final ka = a.chars.where(known.contains).length, kb = b.chars.where(known.contains).length;
        return (kb > 0 ? 1 : 0).compareTo(ka > 0 ? 1 : 0);
      });
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text(
            sound
                ? 'One piece, one sound. Each group shares a sound part and still rhymes with it, so knowing one '
                    'helps you guess how the others are said. The first sound and the tone can differ.'
                : 'One part, many characters. 河 river, 海 sea and 湖 lake all have 氵, the water part. '
                    'Parts holding characters you know come first.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (lib.parts.hasLabels)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Meaning parts')),
                ButtonSegment(value: true, label: Text('Sound parts')),
              ],
              selected: {sound},
              onSelectionChanged: (v) => setState(() => _sound = v.first),
            ),
          ),
        if (order.isEmpty)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No parts match.'))),
        for (final g in order) _GroupCard(g, known, sound: sound),
        const SizedBox(height: 12),
        Text(_sourcesNote, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// A row of characters, the known ones highlighted.
class CharChips extends StatelessWidget {
  const CharChips(this.chars, this.known, {super.key, this.max = 14});
  final List<String> chars;
  final Set<String> known;
  final int max;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 5,
      runSpacing: 5,
      children: [
        for (final c in chars.take(max))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: known.contains(c) ? theme.colorScheme.primaryContainer : null,
              border: Border.all(color: known.contains(c) ? theme.colorScheme.primary : theme.dividerColor),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(c, style: theme.textTheme.titleMedium),
          ),
        if (chars.length > max) Padding(padding: const EdgeInsets.only(top: 4), child: Text('+${chars.length - max}')),
      ],
    );
  }
}

String _title(Library lib, PartGroup g, {required bool sound}) {
  if (sound) {
    final r = pieceReading(lib, g.key);
    return r.isEmpty ? 'Sound part ${g.key}' : 'Rhymes with ${g.key} $r';
  }
  final p = g.part!;
  return p.pinyin.isEmpty ? p.name : '${p.name} · ${p.pinyin}';
}

class _GroupCard extends StatelessWidget {
  const _GroupCard(this.group, this.known, {required this.sound});
  final PartGroup group;
  final Set<String> known;
  final bool sound;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lib = AppScope.of(context).library;
    final k = group.chars.where(known.contains).length;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => PartScreen(group.key, sound: sound))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              SizedBox(width: 56, child: Text(group.show, style: theme.textTheme.displaySmall)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_title(lib, group, sound: sound), style: theme.textTheme.titleSmall),
                    Text('${group.chars.length} characters · $k known', style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    CharChips(group.chars, known, max: 10),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

/// One part (or sound piece): what it means, which characters have it, what to learn next.
class PartScreen extends StatelessWidget {
  const PartScreen(this.groupKey, {super.key, this.sound = false});

  /// A radical number for a part, or the piece itself for a sound group.
  final String groupKey;
  final bool sound;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final lib = scope.library;
    final store = scope.store;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final g = _groups(lib, store, sound: sound).where((g) => g.key == groupKey).firstOrNull;
        final label = sound ? groupKey : (lib.parts.parts[int.tryParse(groupKey)]?.show ?? groupKey);
        if (g == null) {
          return Scaffold(
              appBar: AppBar(title: Text(label)),
              body: Readable(child: const Center(child: Text('No characters with this part are switched on.'))));
        }
        final known = knownChars(lib, store);
        final k = g.chars.where(known.contains).length;
        final words = {for (final e in g.entries) e.id: e}.values.toList();
        final unstarred = words.where((e) => !store.isStarred(e.id)).toList();
        final next = g.chars
            .where((c) => !known.contains(c) && !store.isStarred(g.entryFor[c]!.id))
            .map((c) => g.entryFor[c]!)
            .firstOrNull;
        final p = g.part;
        Widget heading(String t, [String? detail]) => Padding(
              padding: const EdgeInsets.fromLTRB(0, 16, 0, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: theme.textTheme.titleMedium),
                if (detail != null) Text(detail, style: theme.textTheme.bodySmall),
              ]),
            );
        return Scaffold(
          appBar: AppBar(title: Text(sound ? 'Sound part $label' : '$label ${p!.name}')),
          body: Readable(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              children: [
                Row(
                  children: [
                    SizedBox(width: 76, child: Text(label, style: theme.textTheme.displayMedium)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_title(lib, g, sound: sound), style: theme.textTheme.titleMedium),
                          if (p != null && p.show != p.main)
                            Text('A form of ${p.main}.', style: theme.textTheme.bodyMedium),
                          if (p != null && p.meanings.isNotEmpty)
                            Text('Dictionary: ${p.meanings.join('; ')}', style: theme.textTheme.bodySmall),
                          if (p != null) Text('Kangxi radical ${p.id}.', style: theme.textTheme.bodySmall),
                          if (sound)
                            Text('$label is the sound part of each of these, and they still rhyme with it. '
                                'The first sound and the tone can differ.',
                                style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('You know $k of ${g.chars.length}', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                CharChips(g.chars, known, max: 60),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.school_outlined),
                      label: const Text('Practise these'),
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => PracticeScreen(ids: [for (final e in words) e.id]))),
                    ),
                    OutlinedButton.icon(
                      icon: Icon(unstarred.isEmpty ? Icons.star : Icons.star_border),
                      label: Text(unstarred.isEmpty ? 'All starred' : 'Star ${unstarred.length}'),
                      onPressed: unstarred.isEmpty
                          ? null
                          : () async {
                              for (final e in unstarred) {
                                await store.toggleStar(e.id);
                              }
                            },
                    ),
                  ],
                ),
                if (next != null) ...[
                  heading('Next to learn', 'The easiest one you haven\'t started.'),
                  Card(
                    color: theme.colorScheme.primaryContainer,
                    child: ListTile(
                      title: HanziText(next, style: theme.textTheme.headlineSmall),
                      subtitle: Text('${next.pinyin} · ${next.gloss}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: StarButton(next),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => EntryScreen(next))),
                    ),
                  ),
                ],
                heading('Words (${words.length})',
                    'Each character on its own, or the easiest word that uses it. Easiest first.'),
                for (final e in words) EntryTile(e),
                const SizedBox(height: 16),
                Text(_sourcesNote, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// On a word page: the pieces of each character, with links to its part and sound groups.
class PartsCard extends StatelessWidget {
  const PartsCard(this.entry, {super.key});
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final lib = scope.library;
    final store = scope.store;
    final cp = lib.parts;
    final theme = Theme.of(context);
    if (entry.isSentence || cp.isEmpty) return const SizedBox.shrink();
    final chars = [
      for (final c in entry.simplified.runes.map(String.fromCharCode).toSet())
        if (cp.chars[c] case final i? when i.pieces.isNotEmpty || i.part != null) c,
    ].take(4).toList();
    if (chars.isEmpty) return const SizedBox.shrink();
    final meaning = {for (final g in cp.meaningGroups(lib.entries, store.shows)) g.key: g};
    final sound = cp.hasLabels ? {for (final g in cp.soundGroups(lib.entries, store.shows)) g.key: g} : const <String, PartGroup>{};
    void open(String key, {bool sound = false}) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => PartScreen(key, sound: sound)));
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Parts', style: theme.textTheme.titleSmall),
          Text('What each character is drawn with. Tap a part to see other characters that share it.',
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final c in chars)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Builder(builder: (context) {
                  final i = cp.chars[c]!;
                  final part = cp.partOf(c);
                  final mg = part == null ? null : meaning['${part.id}'];
                  final sg = i.sound == null ? null : sound[i.sound];
                  final labels = [
                    if (i.meaning != null) '${i.meaning} is the meaning part',
                    if (i.sound != null) '${i.sound} is the sound part',
                  ];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text(c, style: theme.textTheme.headlineMedium),
                        if (i.pieces.length > 1) ...[
                          const SizedBox(width: 10),
                          Text('= ${i.pieces.join(' + ')}', style: theme.textTheme.titleMedium),
                        ],
                      ]),
                      if (part != null)
                        _LinkLine(
                          '${i.form ?? part.show} ${part.name}${part.pinyin.isEmpty ? '' : ' (${part.pinyin})'} · dictionary part',
                          mg == null || mg.chars.length < 2 ? null : 'with ${mg.chars.where((x) => x != c).take(4).join(' ')}',
                          mg == null ? null : () => open(mg.key),
                        ),
                      if (labels.isNotEmpty) Text(labels.join(', '), style: theme.textTheme.bodySmall),
                      if (sg != null)
                        _LinkLine('Rhymes with ${i.sound}', sg.chars.where((x) => x != c).take(5).join(' '),
                            () => open(sg.key, sound: true)),
                    ],
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }
}

class _LinkLine extends StatelessWidget {
  const _LinkLine(this.text, this.more, this.onTap);
  final String text;
  final String? more;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: text),
            if (more != null && more!.isNotEmpty)
              TextSpan(text: '  $more', style: TextStyle(color: theme.colorScheme.primary)),
          ])),
        ),
        if (onTap != null) Icon(Icons.chevron_right, size: 18, color: theme.colorScheme.primary),
      ]),
    );
    return onTap == null ? line : InkWell(onTap: onTap, child: line);
  }
}
