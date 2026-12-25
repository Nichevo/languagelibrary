import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/speaker.dart';
import '../data/journey.dart';
import '../data/stories.dart';
import '../models/entry.dart';
import 'common.dart';
import 'entry_screen.dart';
import 'wide.dart';

/// Screens at least this wide (a foldable opened up, a tablet) show two story
/// pages side by side, like an open book.
const _bookWidth = 700.0;

/// Reading speeds. The rate is the phone voice's (0.5 is its normal pace);
/// slower speeds also leave a longer gap between sentences.
const _speeds = [
  (label: 'Normal', rate: 0.45, pause: Duration(milliseconds: 300)),
  (label: 'Slow', rate: 0.3, pause: Duration(milliseconds: 700)),
  (label: 'Very slow', rate: 0.2, pause: Duration(milliseconds: 1100)),
];

/// Reading settings and finished stories, kept on this device.
class _ReadPrefs {
  static const _pinyin = 'read.pinyin', _english = 'read.english', _slow = 'read.slow', _speed = 'read.speed',
      _done = 'read.finished';

  static Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  static Future<({bool pinyin, bool english, int speed})> settings() async {
    final p = await _p;
    return (
      pinyin: p.getBool(_pinyin) ?? true,
      english: p.getBool(_english) ?? true,
      // The old on/off Slower switch becomes Slow.
      speed: p.getInt(_speed) ?? ((p.getBool(_slow) ?? false) ? 1 : 0),
    );
  }

  static Future<void> save({required bool pinyin, required bool english, required int speed}) async {
    final p = await _p;
    await p.setBool(_pinyin, pinyin);
    await p.setBool(_english, english);
    await p.setInt(_speed, speed);
  }

  static Future<Set<String>> finished() async => {...?(await _p).getStringList(_done)};

  static Future<void> markFinished(String id) async {
    final p = await _p;
    final done = {...?p.getStringList(_done), id};
    await p.setStringList(_done, done.toList());
  }
}

/// Learn > Read along: the shelf of stories, the ones you know most of first.
class StoryShelfScreen extends StatefulWidget {
  const StoryShelfScreen({super.key, this.stories});

  /// Already loaded stories (tests); otherwise loaded from the app's assets.
  final Stories? stories;

  @override
  State<StoryShelfScreen> createState() => _StoryShelfScreenState();
}

class _StoryShelfScreenState extends State<StoryShelfScreen> {
  late final Future<Stories> _stories = widget.stories != null ? Future.value(widget.stories) : Stories.load();
  Set<String> _finished = {};
  bool _easiest = false;

  @override
  void initState() {
    super.initState();
    _refreshFinished();
  }

  Future<void> _refreshFinished() async {
    final f = await _ReadPrefs.finished();
    if (mounted) setState(() => _finished = f);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Read along')),
      body: FutureBuilder<Stories>(
        future: _stories,
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = snap.data!.stories;
          if (all.isEmpty) return const Center(child: Text('No stories yet.'));
          return ListenableBuilder(
            listenable: scope.store,
            builder: (context, _) {
              final have = yourWords(scope.library, scope.store);
              final share = {for (final s in all) s.id: s.shareIn(have)};
              final list = [...all]..sort(_easiest
                  ? _byEase
                  : (a, b) {
                      // Stories you know most of first; short ones break ties.
                      final c = (share[b.id]! * 20).round().compareTo((share[a.id]! * 20).round());
                      return c != 0 ? c : _byEase(a, b);
                    });
              return Readable(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                      child: Text(
                        'Picture stories read aloud, with pinyin over every word and the English underneath. '
                        'Tap any word to see what it means.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    Wrap(spacing: 8, children: [
                      ChoiceChip(
                          label: const Text('Best for you'),
                          selected: !_easiest,
                          onSelected: (_) => setState(() => _easiest = false)),
                      ChoiceChip(
                          label: const Text('Easiest first'),
                          selected: _easiest,
                          onSelected: (_) => setState(() => _easiest = true)),
                    ]),
                    const SizedBox(height: 8),
                    for (final s in list)
                      _StoryTile(
                        story: s,
                        share: share[s.id]!,
                        finished: _finished.contains(s.id),
                        onTap: () async {
                          await Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => StoryReaderScreen(story: s, stories: snap.data!)));
                          _refreshFinished();
                        },
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                      child: Text(
                        'Stories from the African Storybook, in Mandarin by the Global African Storybook Project '
                        '(Storybooks Canada). Each story lists its writer, illustrator, translator and licence.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

int _byEase(Story a, Story b) {
  final c = a.level.compareTo(b.level);
  return c != 0 ? c : a.wordCount.compareTo(b.wordCount);
}

class _StoryTile extends StatelessWidget {
  const _StoryTile({required this.story, required this.share, required this.finished, required this.onTap});

  final Story story;
  final double share;
  final bool finished;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = (share * 100).round();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(story.titleText, style: theme.textTheme.titleLarge),
                Text(story.titleEnglish, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 4),
                Text('${story.levelLabel} · ${story.pages.length} pages · ${story.wordCount} words',
                    style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: share, minHeight: 6),
                ),
                const SizedBox(height: 2),
                Text('$pct% of the words are in your words', style: theme.textTheme.bodySmall),
              ]),
            ),
            const SizedBox(width: 8),
            if (finished)
              Tooltip(message: 'Read', child: Icon(Icons.check_circle, color: theme.colorScheme.primary))
            else
              const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}

/// Where the reading is: page, unit and sentence.
typedef _Pos = ({int page, int unit, int sent});

/// One story, read aloud sentence by sentence. Each word lights up as the
/// phone's voice reaches it; the sentence and its English are shaded.
class StoryReaderScreen extends StatefulWidget {
  const StoryReaderScreen({super.key, required this.story, required this.stories});

  final Story story;
  final Stories stories;

  @override
  State<StoryReaderScreen> createState() => _StoryReaderScreenState();
}

class _StoryReaderScreenState extends State<StoryReaderScreen> {
  late final List<_Pos> _order = [
    for (var p = 0; p < widget.story.pages.length; p++)
      for (var u = 0; u < widget.story.pages[p].length; u++)
        for (var s = 0; s < widget.story.pages[p][u].sentences.length; s++) (page: p, unit: u, sent: s),
  ];
  late final List<GlobalKey> _paragraphKeys = [for (final _ in widget.story.pages) GlobalKey()];
  bool _pinyin = true, _english = true;
  int _speed = 0;
  bool _playing = false, _started = false;
  int _pos = 0, _word = -1, _gen = 0;
  final Set<String> _tapped = {};
  late Speaker _speaker;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _speaker = AppScope.of(context).speaker;
  }

  @override
  void initState() {
    super.initState();
    _ReadPrefs.settings().then((s) {
      if (!mounted) return;
      setState(() {
        _pinyin = s.pinyin;
        _english = s.english;
        _speed = s.speed.clamp(0, _speeds.length - 1);
      });
    });
  }

  @override
  void dispose() {
    _gen++;
    if (_playing) _speaker.stop();
    super.dispose();
  }

  void _saveSettings() => _ReadPrefs.save(pinyin: _pinyin, english: _english, speed: _speed);

  /// Keep the paragraph being read in view as the reading moves on.
  void _showPage(int page) {
    final target = _paragraphKeys[page].currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(target,
        alignment: 0.15,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut);
  }

  Future<void> _play() async {
    final speaker = _speaker;
    final gen = ++_gen;
    setState(() {
      _playing = true;
      _started = true;
      if (_pos >= _order.length) _pos = 0;
    });
    while (mounted && gen == _gen && _pos < _order.length) {
      final at = _order[_pos];
      _showPage(at.page);
      final sentence = widget.story.pages[at.page][at.unit].sentences[at.sent];
      final starts = <int>[];
      var offset = 0;
      for (final w in sentence) {
        starts.add(offset);
        offset += w.text.length;
      }
      setState(() => _word = -1);
      await speaker.speakTracked(
        sentence.map((w) => w.text).join(),
        rate: _speeds[_speed].rate,
        onWord: (start, _) {
          if (!mounted || gen != _gen) return;
          var i = 0;
          while (i + 1 < starts.length && starts[i + 1] <= start) {
            i++;
          }
          if (i != _word) setState(() => _word = i);
        },
      );
      if (!mounted || gen != _gen) return;
      await Future<void>.delayed(_speeds[_speed].pause);
      if (!mounted || gen != _gen) return;
      setState(() => _pos++);
    }
    if (!mounted || gen != _gen) return;
    setState(() {
      _playing = false;
      _pos = _order.length - 1;
      _word = -1;
    });
    _finish();
  }

  void _stop() {
    _gen++;
    if (!_playing) return;
    _speaker.stop();
    if (mounted) setState(() => _playing = false);
  }

  void _step(int by) {
    final wasPlaying = _playing;
    _stop();
    setState(() {
      _started = true;
      _pos = (_pos + by).clamp(0, _order.length - 1);
      _word = -1;
    });
    _showPage(_order[_pos].page);
    if (wasPlaying) _play();
  }

  Future<void> _finish() async {
    await _ReadPrefs.markFinished(widget.story.id);
    if (!mounted) return;
    final scope = AppScope.of(context);
    final have = yourWords(scope.library, scope.store);
    final seen = <String>{};
    final fresh = <StoryWord>[
      for (final w in widget.story.words)
        if (w.entryId != null && !have.contains(w.entryId) && seen.add(w.entryId!)) w,
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FinishedSheet(story: widget.story, fresh: fresh, tapped: _tapped.length),
    );
  }

  void _tapWord(_Pos at, int index) {
    final w = widget.story.pages[at.page][at.unit].sentences[at.sent][index];
    if (!w.isWord) return;
    _stop();
    _tapped.add(w.text);
    setState(() {
      _started = true;
      _pos = _order.indexOf(at);
      _word = index;
    });
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _WordSheet(word: w, stories: widget.stories),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final story = widget.story;
    final at = _order[_pos.clamp(0, _order.length - 1)];
    return Scaffold(
      appBar: AppBar(
        title: Text(story.titleText),
        actions: [
          IconButton(
            tooltip: 'About this story',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text('${story.titleText} · ${story.titleEnglish}'),
                content: Text('${story.credit}\n\nFrom the African Storybook, in Mandarin by the Global African '
                    'Storybook Project. Original: ${story.original}\n\nPinyin and word meanings come from '
                    'CC-CEDICT and this app\'s word list; the words were split and read by machine.'),
                actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
              ),
            ),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Wrap(spacing: 8, children: [
            FilterChip(
              label: const Text('Pinyin'),
              selected: _pinyin,
              onSelected: (v) {
                setState(() => _pinyin = v);
                _saveSettings();
              },
            ),
            FilterChip(
              label: const Text('English'),
              selected: _english,
              onSelected: (v) {
                setState(() => _english = v);
                _saveSettings();
              },
            ),
            ActionChip(
              avatar: const Icon(Icons.speed, size: 18),
              label: Text('Speed: ${_speeds[_speed].label}'),
              tooltip: 'Tap to change how fast it reads',
              onPressed: () {
                setState(() => _speed = (_speed + 1) % _speeds.length);
                _saveSettings();
              },
            ),
          ]),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final big = box.maxWidth >= _bookWidth;
            // The whole story on one scrolling page: picture-book pages are
            // often one sentence each, so each becomes a numbered paragraph.
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(big ? 32 : 18, 12, big ? 32 : 18, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(story.titleEnglish, style: theme.textTheme.titleMedium),
                    Text(story.credit, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 16),
                    for (var p = 0; p < story.pages.length; p++) _page(p, at, theme, big: big),
                  ]),
                ),
              ),
            );
          }),
        ),
        _controls(theme),
      ]),
    );
  }

  Widget _controls(ThemeData theme) {
    final pages = widget.story.pages.length;
    final shown = '¶ ${_order[_pos.clamp(0, _order.length - 1)].page + 1} of $pages';
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Row(children: [
          Expanded(child: Text(shown, style: theme.textTheme.bodySmall)),
          IconButton(
              tooltip: 'Previous sentence', onPressed: _pos > 0 ? () => _step(-1) : null, icon: const Icon(Icons.skip_previous)),
          const SizedBox(width: 4),
          FilledButton(
            style: FilledButton.styleFrom(shape: const CircleBorder(), padding: const EdgeInsets.all(16)),
            onPressed: _playing ? _stop : _play,
            child: Icon(_playing ? Icons.pause : Icons.play_arrow, size: 30, semanticLabel: _playing ? 'Pause' : 'Read aloud'),
          ),
          const SizedBox(width: 4),
          IconButton(
              tooltip: 'Next sentence',
              onPressed: _pos < _order.length - 1 ? () => _step(1) : null,
              icon: const Icon(Icons.skip_next)),
          const Expanded(child: SizedBox()),
        ]),
      ),
    );
  }

  Widget _page(int p, _Pos at, ThemeData theme, {required bool big}) {
    final story = widget.story;
    final scope = AppScope.of(context);
    final have = yourWords(scope.library, scope.store);
    // Mark words that aren't yours yet only once you have some words: on a
    // fresh start every word would be marked.
    final mark = have.length >= 20;
    final shade = theme.colorScheme.primaryContainer.withValues(alpha: 0.45);
    return Column(
      key: _paragraphKeys[p],
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¶ ${p + 1}', style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
        const SizedBox(height: 4),
        for (var u = 0; u < story.pages[p].length; u++)
          Builder(builder: (context) {
            final unit = story.pages[p][u];
            final current = _started && at.page == p && at.unit == u;
            return Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              decoration: BoxDecoration(
                color: current ? shade : null,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var s = 0; s < unit.sentences.length; s++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Wrap(
                      spacing: 1,
                      runSpacing: _pinyin ? 8 : 4,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        for (var k = 0; k < unit.sentences[s].length; k++)
                          _wordView(unit.sentences[s][k], theme,
                              big: big,
                              lit: current && at.sent == s && _word == k,
                              fresh: mark &&
                                  (unit.sentences[s][k].entryId == null ||
                                      !have.contains(unit.sentences[s][k].entryId)),
                              onTap: () => _tapWord((page: p, unit: u, sent: s), k)),
                      ],
                    ),
                  ),
                if (_english)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(unit.english,
                        style: theme.textTheme.bodyLarge?.copyWith(
                            color: current ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
                            height: 1.4)),
                  ),
              ]),
            );
          }),
      ],
    );
  }

  Widget _wordView(StoryWord w, ThemeData theme,
      {required bool big, required bool lit, required bool fresh, required VoidCallback onTap}) {
    final size = big ? 28.0 : 25.0;
    final hanzi = Text(w.text, style: TextStyle(fontSize: size, height: 1.25, color: lit ? Colors.black : null));
    if (!w.isWord) {
      return Padding(padding: EdgeInsets.only(top: _pinyin ? 16 : 0), child: hanzi);
    }
    final underline = fresh && !w.name;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        decoration: BoxDecoration(
          color: lit ? const Color(0xFFFFCF3F) : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_pinyin)
            Text(w.pinyinJoined,
                style: TextStyle(
                    fontSize: big ? 13 : 12,
                    height: 1.2,
                    color: lit ? Colors.black87 : theme.colorScheme.onSurfaceVariant)),
          Container(
            decoration: underline
                ? const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xB3E0562B), width: 1.5)))
                : null,
            child: hanzi,
          ),
        ]),
      ),
    );
  }
}

/// The card that slides up when a word is tapped.
class _WordSheet extends StatelessWidget {
  const _WordSheet({required this.word, required this.stories});

  final StoryWord word;
  final Stories stories;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final Entry? entry = word.entryId == null ? null : scope.library.byId[word.entryId];
    final meaning = entry?.gloss ?? stories.glossary[word.text]?.meaning ?? '';
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        final starred = entry != null && scope.store.isStarred(entry.id);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(word.text, style: const TextStyle(fontSize: 40)),
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(entry?.pinyin ?? word.pinyin ?? '', style: theme.textTheme.titleLarge),
                ),
              ]),
              if (meaning.isNotEmpty) Text(meaning, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 4),
              Text(
                word.name
                    ? 'A name in this story.'
                    : entry == null
                        ? 'Not in the word library; meaning from CC-CEDICT.'
                        : starred
                            ? 'In your words.'
                            : entry.hsk != null
                                ? 'HSK ${entry.hsk} word.'
                                : 'In the word library.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.volume_up),
                  label: const Text('Hear it'),
                  onPressed: () => entry != null
                      ? scope.speaker.play(entry, female: scope.store.femaleVoice, slow: scope.store.slowAudio)
                      : scope.speaker.speakText(word.text, slow: scope.store.slowAudio),
                ),
                if (entry != null)
                  FilledButton.tonalIcon(
                    icon: Icon(starred ? Icons.star : Icons.star_border),
                    label: Text(starred ? 'In your words' : 'Add to my words'),
                    onPressed: () => scope.store.toggleStar(entry.id),
                  ),
                if (entry != null)
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => EntryScreen(entry)));
                    },
                    child: const Text('Open word page'),
                  ),
              ]),
            ]),
          ),
        );
      },
    );
  }
}

/// A short recap at the end of a story, with its new words to add.
class _FinishedSheet extends StatelessWidget {
  const _FinishedSheet({required this.story, required this.fresh, required this.tapped});

  final Story story;
  final List<StoryWord> fresh;
  final int tapped;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            children: [
              Text('Story finished', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                '${story.wordCount} words read · ${fresh.length} library words new to you'
                '${tapped > 0 ? ' · $tapped tapped' : ''}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              for (final w in fresh.take(15))
                if (scope.library.byId[w.entryId] case final e?)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    // Tap the word (or the speaker) to hear it again.
                    onTap: () => scope.speaker.play(e, female: scope.store.femaleVoice, slow: scope.store.slowAudio),
                    leading: Icon(Icons.volume_up, semanticLabel: 'Hear ${e.simplified}', color: theme.colorScheme.primary),
                    title: Text('${e.simplified}  ${e.pinyin}'),
                    subtitle: Text(e.gloss, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(
                      tooltip: scope.store.isStarred(e.id) ? 'In your words' : 'Add to my words',
                      icon: Icon(scope.store.isStarred(e.id) ? Icons.star : Icons.star_border),
                      onPressed: () => scope.store.toggleStar(e.id),
                    ),
                  ),
              const SizedBox(height: 8),
              Text(story.credit, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
