part of 'profile_page.dart';

// Settings > Appearance > Ambient light: the light of the artwork behind the pages
// (widgets/ambient.dart) and the glow in a video's black bars (mpv/extras/picture_effects.dart),
// each part of them on a slider, in colours of your own when you like. The page these are on is
// lit by a picture of yours, so what is moved is seen at once.

/// A light to start from: what differs from the light as it comes.
typedef _LightLook = ({String name, Map<Setting<Object?>, Object> set});

final _lightLooks = <_LightLook>[
  (name: 'VyseTV', set: const {}),
  (name: 'Bright', set: {AppSettings.ambientPower: 200, AppSettings.ambientReach: 140}),
  (name: 'Vivid', set: {AppSettings.ambientPower: 230, AppSettings.ambientReach: 150, AppSettings.ambientRich: 150}),
  (name: 'Dreamy', set: {AppSettings.ambientPower: 180, AppSettings.ambientReach: 175, AppSettings.ambientSoft: 180, AppSettings.ambientDrift: 50}),
  (
    name: 'Aurora',
    set: {
      AppSettings.ambientPower: 220, AppSettings.ambientReach: 150, AppSettings.ambientDrift: 60, //
      AppSettings.ambientColour: '5BD68A', AppSettings.ambientColour2: '4C7DFF', AppSettings.ambientColourAmount: 85,
    },
  ),
];

bool _lightIs(_LightLook look) => AppSettings.ambientLook.every((s) => s.value == (look.set[s] ?? s.fallback));

void _setLight(_LightLook look) {
  for (final s in AppSettings.ambientLook) {
    s.set(look.set[s] ?? s.fallback);
  }
}

class _AmbientSettings extends StatefulWidget {
  const _AmbientSettings();

  @override
  State<_AmbientSettings> createState() => _AmbientSettingsState();
}

class _AmbientSettingsState extends State<_AmbientSettings> {
  /// Pictures to try it with: what you are watching and have saved, then what everyone watches.
  List<String> _pictures = const [];
  int _at = 0;

  @override
  void initState() {
    super.initState();
    _pictures = _yours();
    if (_pictures.length < 4) unawaited(_more());
  }

  static List<String> _yours() => {
    for (final m in [for (final e in WatchProgress.continueWatching) e.media, for (final s in MyList.items.value) s.media])
      if (m.backdrop('w780') case final String b) b,
  }.take(6).toList();

  Future<void> _more() async {
    try {
      final found = await Tmdb.list('/trending/all/week');
      if (!mounted) return;
      setState(() => _pictures = {..._pictures, for (final m in found) ?m.backdrop('w780')}.take(6).toList());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => LitBy(
    art: _pictures.isEmpty ? null : _pictures[_at],
    andBack: true,
    child: ListenableBuilder(
      listenable: Listenable.merge([...AppSettings.ambientLook, ...AppSettings.glowLook, AppSettings.ambientLight, AppSettings.pageBack, PlayerEngine.changes]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (AppSettings.pageBack.value.isNotEmpty) _off(context) else ..._pages(context),
          if (!PlayerEngine.isMedia3 && !LinuxTv.isTv)
            _bars(context)
          else if (PlayerEngine.isMedia3)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                tr('Black-bar glow during video playback requires the mpv player (Settings > Playback).'),
                style: TextStyle(fontSize: 12, color: VyseColors.textDim),
              ),
            ),
        ],
      ),
    ),
  );

  /// One colour for every page was picked: there is no light to set.
  Widget _off(BuildContext context) => _Section(
    title: tr('Behind the pages'),
    children: [
      _Row(
        title: tr('Every page is one colour now'),
        subtitle: tr('There is no light to set while a background colour is picked under Look'),
        trailing: _Pill(tr('Use the artwork'), () => AppSettings.pageBack.set('')),
      ),
    ],
  );

  List<Widget> _pages(BuildContext context) {
    final look = _lightLooks.where(_lightIs).firstOrNull?.name ?? 'Yours'; // (names: shown through tr)
    final colour = AppSettings.ambientColour.value;
    return [
      _Section(
        title: tr('Start from'),
        subtitle: tr('This page is lit the way every page will be'),
        children: [
          _Row(
            title: tr('Look'),
            subtitle: look == 'Yours' ? tr('Your own mix. Picking one of these replaces it') : tr('Pick one, then change anything below'),
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<String>(
                value: look,
                options: [for (final l in _lightLooks) l.name],
                label: (l) => tr(l),
                onChanged: (l) => _setLight(_lightLooks.firstWhere((x) => x.name == l)),
              ),
            ),
          ),
          if (_pictures.length > 1)
            _Row(
              title: tr('Try it with'),
              below: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (i, p) in _pictures.indexed)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 10),
                        child: Pressable(
                          onTap: () => setState(() => _at = i),
                          focusRadius: Look.chip,
                          builder: (context, hovered, _) => AnimatedOpacity(
                            duration: Look.quick,
                            opacity: i == _at ? 1 : (hovered ? .8 : .45),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(Look.chip),
                              child: SizedBox(width: 112, height: 63, child: NetImage(url: p)),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
      _Section(
        title: tr('Light'),
        children: [
          _Dial(AppSettings.ambientPower, tr('Brightness'), tr('How strong the light behind a page is. 0 is black'), max: 300),
          _Dial(AppSettings.ambientReach, tr('How far down it comes'), tr('From a glow at the top to a whole page of it'), max: 200),
          _Dial(AppSettings.ambientSoft, tr('Softness'), tr('Lower shows more of the picture\'s shapes'), min: 25, max: 200),
          // (a TV's light keeps still: nothing on it is drawn that needn't be)
          if (!Lean.on) _Dial(AppSettings.ambientDrift, tr('Movement'), tr('The light wanders slowly from side to side. 0 is still'), max: 100),
        ],
      ),
      _Section(
        title: tr('Colour'),
        children: [
          _Dial(AppSettings.ambientRich, tr('Richness'), tr('How strong the colours of the artwork are'), max: 200),
          _LightColour(AppSettings.ambientColour, tr('Colour of your own'), none: tr('Only the artwork\'s')),
          if (colour.isNotEmpty) ...[
            _LightColour(AppSettings.ambientColour2, tr('Second colour'), none: tr('The same one')),
            _Dial(AppSettings.ambientColourAmount, tr('How much colour'), tr('Mixed with the artwork. At 100 every page has your colours and nothing else'), min: 5, max: 100),
          ],
        ],
      ),
    ];
  }

  Widget _bars(BuildContext context) {
    final on = AppSettings.ambientLight.value;
    return _Section(
      title: tr('Around a video'),
      children: [
        _Row(
          title: tr('Ambient lighting'),
          subtitle: tr('Fills the black bars with a soft glow of the picture'),
          trailing: _Toggle(AppSettings.ambientLight),
        ),
        if (on) ...[
          _Dial(AppSettings.glowPower, tr('Glow brightness'), tr('How bright the bars are beside the picture'), min: 20, max: 300),
          _Dial(AppSettings.glowRich, tr('Richness'), tr('How strong the colours of the picture are in it'), max: 250),
          _Dial(AppSettings.glowSoft, tr('Softness'), tr('Lower follows the picture more closely'), min: 25, max: 200),
          _Dial(AppSettings.glowFade, tr('Fade out'), tr('How much it darkens toward the edge of the screen'), max: 100),
          _LightColour(AppSettings.glowColour, tr('Colour of your own'), none: tr("Only the picture's")),
          if (AppSettings.glowColour.value.isNotEmpty) _Dial(AppSettings.glowColourAmount, tr('How much colour'), tr("It still brightens and dims with the film"), min: 5, max: 100),
        ],
      ],
    );
  }
}

/// A colour for a light: none, the accent, a few to pick from, or any other.
class _LightColour extends StatelessWidget {
  const _LightColour(this.setting, this.title, {required this.none});
  final Setting<String> setting;
  final String title, none;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: setting,
    builder: (context, value, _) {
      const colours = _GlassDials._colours, names = _GlassDials._names;
      final at = colours.indexOf(value);
      return _Row(
        title: title,
        subtitle: at == 0
            ? none
            : at < 0
            ? '#$value'
            : tr(names[at]),
        below: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (i, c) in colours.indexed) _Swatch(c, i == 0 ? none : tr(names[i]), setting: setting),
            _BackSwatch(value: at < 0 ? value : null, name: tr('Your own colour'), on: at < 0, onTap: () => _own(context, value)),
          ],
        ),
      );
    },
  );

  Future<void> _own(BuildContext context, String now) async {
    final v = await showVyseDialog<String>(context: context, builder: (context) => _ColourDialog(start: now));
    if (v != null) setting.set(v);
  }
}

/// A small button with a word on it, at the end of a row.
class _Pill extends StatelessWidget {
  const _Pill(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 18,
    builder: (context, hovered, _) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: Look.box(color: Look.fillFor(hovered), borderRadius: BorderRadius.circular(18)),
      child: ownText(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
    ),
  );
}

/// Settings > Playback > Subtitles: the languages you understand.
class _UnderstoodRow extends StatelessWidget {
  const _UnderstoodRow();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.understood, AppSettings.autoSubtitles, AppSettings.subtitleLanguage]),
    builder: (context, _) {
      if (!AppSettings.subtitlesEnabled) return const SizedBox.shrink();
      final mine = Understood.languages;
      return Column(
        children: [
          _Row(
            title: tr('Languages you understand'),
            subtitle: mine.isEmpty
                ? tr("Pick yours and subtitles come on by themselves only when what's spoken is in none of them")
                : tr('{languages}. Anything else starts with {subtitles} subtitles', {'languages': [for (final l in mine) tr(l)].join(', '), 'subtitles': tr(AppSettings.subtitleLanguage.value)}),
            trailing: _Pill(mine.isEmpty ? tr('Choose') : tr('Change'), () => showVyseDialog<void>(context: context, useRootNavigator: true, builder: (_) => const _UnderstoodDialog())),
          ),
          if (mine.isNotEmpty) ...[
            Divider(height: 1, thickness: 1, color: VyseColors.stroke),
            _Row(
              title: tr('Subtitles for foreign parts'),
              subtitle: tr('When you understand the sound, lines spoken in another language still get subtitles, if the video has its own for them'),
              trailing: _Toggle(AppSettings.foreignParts),
            ),
          ],
        ],
      );
    },
  );
}

class _UnderstoodDialog extends StatelessWidget {
  const _UnderstoodDialog();

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Languages you understand'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 520,
      height: math.min(420, MediaQuery.sizeOf(context).height * .55),
      child: SingleChildScrollView(
        child: ValueListenableBuilder(
          valueListenable: AppSettings.understood,
          builder: (context, _, _) {
            final mine = Understood.languages;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in subtitleLanguages)
                  Pressable(
                    onTap: () => Understood.toggle(l),
                    focusRadius: 18,
                    builder: (context, hovered, _) {
                      final on = mine.contains(l);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: Look.box(color: on ? Colors.white : Look.fillFor(hovered), borderRadius: BorderRadius.circular(18)),
                        child: ownText(tr(l), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? Colors.black : VyseColors.textSoft)),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    ),
    actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done')))],
  );
}

/// Settings > Playback > Live TV.
class _LiveTvSection extends StatelessWidget {
  const _LiveTvSection();

  @override
  Widget build(BuildContext context) => _Section(
    title: tr('Live TV'),
    children: [
      _Row(
        title: tr('Clock'),
        subtitle: tr('How the guide, the matches and the player write the time'),
        below: _Segmented<bool>(setting: AppSettings.clock12, options: const [false, true], label: (h) => h ? tr('12-hour (5:05 PM)') : tr('24-hour (17:05)')),
      ),
    ],
  );
}
