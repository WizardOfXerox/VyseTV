// What your Discord status says, for everything VyseTV can be doing. Pure: a snapshot of what is
// on goes in, the activity Discord is sent comes out (discord_presence.dart sends it).
//
// How it reads in Discord:
//   a film       Watching · "Interstellar (2014)" / "Movie", the poster, a progress bar
//   an episode   Watching · "Breaking Bad" / "S2 · E5 · Breakage"
//   anime        Watching · "Frieren" / "Episode 12 · ...", or "Anime film"
//   Live TV      Watching · "BBC One" / "Live TV", the channel's logo, time since tuning in
//   a song       Listening · song / artist, the album as the picture's text, album art, a bar
//   audiobook    Listening · book / "Chapter 3 of 19 · author", the cover, a bar for the chapter
//   manga        Playing VyseTV · "Reading One Piece" / "Chapter 1084 · Page 12 of 18", the cover
//   a Party      Playing VyseTV · "In a Party · Movie Night" / "In the voice call (3 of 6)"
//   browsing     Playing VyseTV · "Browsing Home", time since VyseTV opened
// Media sets the member list's line to the title ("Watching Interstellar (2014)", "Listening to
// <song>"); paused media says "Paused" and where, with no clock running. Every state has the
// buttons "Get VyseTV" and "Join the VyseTV Discord" (Discord shows them to everyone else).
//
// Never shown: anything of a private Party (not its name, size or voice call), titles and
// pictures with Show titles off, and adult anime or manga by name.

import '../../widgets/common.dart' show discordInvite;

/// VyseTV's application on Discord and the pictures and links its status uses.
abstract final class VyseDiscord {
  /// The "VyseTV" application in Discord's Developer Portal (a public value).
  static const clientId = '1430114242815725579';
  static const site = 'https://vysetv.cc';
  static const icon = 'https://vysetv.cc/assets/icon-512.png';
  static const invite = discordInvite;
}

/// Discord's kinds of activity (RPC takes these four).
abstract final class DiscordType {
  static const playing = 0;
  static const listening = 2;
  static const watching = 3;
}

/// Which line the member list shows after "Watching" / "Listening to" / "Playing".
abstract final class DiscordLine {
  static const name = 0; // "Playing VyseTV"
  static const details = 2; // "Watching Interstellar (2014)"
}

/// A film, an episode or an anime in the video player.
class NowWatching {
  const NowWatching({
    required this.title,
    required this.at,
    this.year,
    this.image,
    this.link,
    this.show = false,
    this.anime = false,
    this.adult = false,
    this.season,
    this.episode,
    this.episodeName,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.paused = false,
    this.watchParty = false,
  });

  final String title;
  final String? year;

  /// The poster (an https address, already checked by whoever made this).
  final String? image;

  /// The title's page (TMDB, AniList): the title and the poster link there.
  final String? link;
  final bool show;
  final bool anime;

  /// AniList marks it 18+: never named.
  final bool adult;
  final int? season;
  final int? episode;
  final String? episodeName;
  final Duration position;
  final Duration duration;
  final bool paused;

  /// Played in your Party room, for everyone in it.
  final bool watchParty;

  /// When [position] was read.
  final DateTime at;
}

/// A channel (or a film from a portal) in the Live TV player.
class NowChannel {
  const NowChannel({required this.name, required this.since, required this.at, this.logo, this.live = true, this.paused = false, this.position = Duration.zero, this.duration = Duration.zero});
  final String name;
  final String? logo;
  final bool live;
  final bool paused;

  /// When it was tuned in.
  final DateTime since;
  final Duration position;
  final Duration duration;
  final DateTime at;
}

/// The song on in Music.
class NowSong {
  const NowSong({required this.title, required this.at, this.artist = '', this.album = '', this.image, this.position = Duration.zero, this.duration = Duration.zero, this.paused = false, this.pausedAt});
  final String title;
  final String artist;
  final String album;
  final String? image;
  final Duration position;
  final Duration duration;
  final bool paused;

  /// Since when it has been paused (a song paused for long is no longer what you're doing).
  final DateTime? pausedAt;
  final DateTime at;
}

/// The audiobook on.
class NowBook {
  const NowBook({
    required this.title,
    required this.at,
    this.author,
    this.image,
    this.chapter = 0,
    this.chapters = 0,
    this.chapterTitle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.paused = false,
    this.pausedAt,
  });
  final String title;
  final String? author;
  final String? image;

  /// The chapter on (0 = the first) and how many there are.
  final int chapter;
  final int chapters;
  final String? chapterTitle;
  final Duration position;
  final Duration duration;
  final bool paused;
  final DateTime? pausedAt;
  final DateTime at;
}

/// A manga open in the reader.
class NowReading {
  const NowReading({required this.title, required this.since, this.image, this.chapter = '', this.page = 0, this.pages = 0, this.adult = false});
  final String title;
  final String? image;

  /// "Chapter 1084" (the reader's own label).
  final String chapter;

  /// 1 = the first page; 0 when not known yet.
  final int page;
  final int pages;
  final bool adult;
  final DateTime since;
}

/// Your Party room, only ever a public one (a private room is never made into this).
class NowParty {
  const NowParty({required this.id, required this.name, required this.members, required this.limit, this.inCall = 0, this.since});
  final String id;
  final String name;
  final int members;
  final int limit;

  /// How many are in its voice call, you included; 0 when you aren't in it.
  final int inCall;

  /// When you joined the call.
  final DateTime? since;
}

/// Everything on at one moment.
class PresenceSnapshot {
  const PresenceSnapshot({
    required this.started,
    this.section = 'home',
    this.inSettings = false,
    this.video,
    this.channel,
    this.song,
    this.book,
    this.reading,
    this.party,
  });

  /// When VyseTV opened (browsing shows the time since).
  final DateTime started;

  /// The navbar section on screen (core/nav_sections.dart ids).
  final String section;
  final bool inSettings;
  final NowWatching? video;
  final NowChannel? channel;
  final NowSong? song;
  final NowBook? book;
  final NowReading? reading;
  final NowParty? party;
}

/// A paused song or book stops being your status after this long.
const pausedAudioLasts = Duration(minutes: 10);

/// The activity for [s]. [titles] off: what kind of thing, never which.
Map<String, dynamic> discordActivity(PresenceSnapshot s, {required bool titles, required DateTime now}) {
  final v = s.video;
  if (v != null) return _video(v, s.party, titles: titles && !v.adult);
  final c = s.channel;
  if (c != null) return _channel(c, titles: titles);
  final b = s.book, song = s.song;
  if (b != null && _current(b.paused, b.pausedAt, now)) return _book(b, titles: titles);
  if (song != null && _current(song.paused, song.pausedAt, now)) return _song(song, titles: titles);
  final r = s.reading;
  if (r != null) return _reading(r, titles: titles && !r.adult);
  final p = s.party;
  if (p != null) return _party(p, s.started, titles: titles);
  return _browsing(s);
}

bool _current(bool paused, DateTime? pausedAt, DateTime now) => !paused || pausedAt == null || now.difference(pausedAt) < pausedAudioLasts;

/// What browsing each part of the app reads as.
String browsingLine(String section, {bool settings = false}) {
  if (settings) return 'In Settings';
  return switch (section) {
    'home' => 'Browsing Home',
    'discover' => 'Discovering something to watch',
    'search' => 'Searching',
    'movies' => 'Browsing Movies',
    'tv' => 'Browsing TV Shows',
    'anime' => 'Browsing Anime',
    'calendar' => 'Browsing the Calendar',
    'top' => 'Browsing Top Rated',
    'party' => 'Hanging out in Party',
    'list' => 'Browsing My List',
    'downloads' => 'Browsing Downloads',
    'history' => 'Browsing History',
    'servers' => 'Browsing media servers',
    'manga' => 'Browsing Manga',
    'music' => 'Browsing Music',
    'audiobooks' => 'Browsing Audiobooks',
    'live' => 'Browsing Live TV',
    _ => 'Browsing VyseTV',
  };
}

// ───────── the states ─────────

Map<String, dynamic> _video(NowWatching v, NowParty? party, {required bool titles}) {
  final ep = v.episode;
  // anime is numbered straight through (season 0): no season
  final noSeason = v.anime || v.season == null || v.season == 0;
  final shortEp = !v.show || ep == null ? null : (noSeason ? 'Episode $ep' : 'S${v.season} · E$ep');
  final longEp = !v.show || ep == null ? null : (noSeason ? 'Episode $ep' : 'Season ${v.season}, Episode $ep');
  final together = v.watchParty && party != null;
  final String? state;
  if (!titles) {
    state = _join([if (v.paused) 'Paused', if (together) 'Watch party']);
  } else if (v.paused) {
    state = _join(['Paused', ?shortEp, _at(v.position, v.duration), if (together) 'Watch party']);
  } else {
    final what = v.show ? (shortEp == null ? 'Series' : _join([shortEp, ?_clean(v.episodeName)])) : (v.anime ? 'Anime film' : 'Movie');
    state = _join([?what, if (together) 'Watch party']);
  }
  final name = v.show || v.year == null || v.year!.isEmpty ? v.title : '${v.title} (${v.year})';
  return _activity(
    type: DiscordType.watching,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? name : (v.anime ? 'Watching anime' : (v.show ? 'Watching a show' : 'Watching a movie')),
    detailsUrl: titles ? v.link : null,
    state: state,
    timestamps: v.paused ? null : _bar(v.at, v.position, v.duration),
    image: titles ? v.image : null,
    imageText: titles ? (longEp == null ? name : '${v.title} · $longEp') : null,
    imageUrl: titles ? v.link : null,
    party: together ? party : null,
  );
}

Map<String, dynamic> _channel(NowChannel c, {required bool titles}) {
  final kind = c.live ? 'Live TV' : 'On demand';
  return _activity(
    type: DiscordType.watching,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? c.name : 'Watching Live TV',
    state: c.paused ? (c.live ? '$kind · Paused' : _join(['Paused', _at(c.position, c.duration)])) : kind,
    timestamps: c.paused ? null : (c.live ? {'start': c.since.millisecondsSinceEpoch} : _bar(c.at, c.position, c.duration)),
    image: titles ? c.logo : null,
    imageText: titles ? c.name : null,
  );
}

Map<String, dynamic> _song(NowSong s, {required bool titles}) {
  final artist = _clean(s.artist);
  return _activity(
    type: DiscordType.listening,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? s.title : 'Listening to music',
    state: titles ? (s.paused ? _join(['Paused', ?artist]) : artist) : (s.paused ? 'Paused' : null),
    timestamps: s.paused ? null : _bar(s.at, s.position, s.duration),
    image: titles ? s.image : null,
    // (on a Listening status the picture's text is the album line, as on Spotify's)
    imageText: titles ? (_clean(s.album) ?? s.title) : null,
  );
}

Map<String, dynamic> _book(NowBook b, {required bool titles}) {
  final n = b.chapter + 1;
  final chapter = b.chapters > 1 ? 'Chapter $n of ${b.chapters}' : 'Chapter $n';
  final author = _clean(b.author);
  // its own title when it says more than the number ("Riddles in the Dark", not "Chapter 5")
  final own = _clean(b.chapterTitle);
  final ownSays = own != null && !RegExp(r'^(chapter|part|track|ch\.?)?\s*0*\d+$', caseSensitive: false).hasMatch(own) && own != b.title;
  return _activity(
    type: DiscordType.listening,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? b.title : 'Listening to an audiobook',
    state: titles ? (b.paused ? _join(['Paused', chapter]) : _join([chapter, ?author])) : (b.paused ? 'Paused' : null),
    timestamps: b.paused ? null : _bar(b.at, b.position, b.duration),
    image: titles ? b.image : null,
    imageText: titles ? (ownSays ? own : (author == null ? b.title : '${b.title} by $author')) : null,
  );
}

Map<String, dynamic> _reading(NowReading r, {required bool titles}) {
  final page = r.page > 0 ? (r.pages > 0 ? 'Page ${r.page} of ${r.pages}' : 'Page ${r.page}') : null;
  return _activity(
    type: DiscordType.playing,
    line: DiscordLine.name,
    details: titles ? 'Reading ${r.title}' : 'Reading manga',
    state: titles ? _join([?_clean(r.chapter), ?page]) : null,
    timestamps: {'start': r.since.millisecondsSinceEpoch},
    image: titles ? r.image : null,
    imageText: titles ? r.title : null,
  );
}

Map<String, dynamic> _party(NowParty p, DateTime started, {required bool titles}) {
  final room = titles ? _clean(p.name) : null;
  final voice = p.inCall > 0;
  return _activity(
    type: DiscordType.playing,
    line: DiscordLine.name,
    details: room == null ? 'In a Party' : 'In a Party · $room',
    state: voice ? 'In the voice call' : 'Hanging out',
    timestamps: {'start': (voice ? p.since ?? started : started).millisecondsSinceEpoch},
    party: p,
  );
}

Map<String, dynamic> _browsing(PresenceSnapshot s) => _activity(
      type: DiscordType.playing,
      line: DiscordLine.name,
      details: browsingLine(s.section, settings: s.inSettings),
      timestamps: {'start': s.started.millisecondsSinceEpoch},
    );

// ───────── putting one together ─────────

/// [image] null: the VyseTV icon is the big picture and there is no small one.
Map<String, dynamic> _activity({
  required int type,
  required int line,
  required String details,
  String? detailsUrl,
  String? state,
  Map<String, int>? timestamps,
  String? image,
  String? imageText,
  String? imageUrl,
  NowParty? party,
}) {
  final big = discordImage(image);
  final link = _url(detailsUrl);
  final a = <String, dynamic>{
    'type': type,
    'status_display_type': line,
    'details': fitDiscordText(details),
    'details_url': ?link,
    'state': ?fitDiscordText(state),
    'timestamps': ?timestamps,
    'assets': big == null
        // (no picture of its own: the icon, still with its text, which a song's album line is)
        ? {'large_image': VyseDiscord.icon, 'large_text': fitDiscordText(imageText) ?? 'VyseTV', 'large_url': VyseDiscord.site}
        : {
            'large_image': big,
            'large_text': ?fitDiscordText(imageText),
            'large_url': ?_url(imageUrl),
            'small_image': VyseDiscord.icon,
            'small_text': 'VyseTV',
            'small_url': VyseDiscord.site,
          },
    if (party != null) 'party': _partyField(party),
    'buttons': [
      {'label': 'Get VyseTV', 'url': VyseDiscord.site},
      {'label': 'Join the VyseTV Discord', 'url': VyseDiscord.invite},
    ],
  };
  return a;
}

/// Discord writes the size after the state line: "In the voice call (3 of 6)". Those in the
/// call when you're in it, else those in the room; the room's limit as the most.
Map<String, dynamic> _partyField(NowParty p) {
  final n = (p.inCall > 0 ? p.inCall : p.members).clamp(1, 99);
  final most = p.limit < n ? n : p.limit.clamp(1, 99);
  return {
    'id': 'vyse-${_hash(p.id)}',
    'size': [n, most],
  };
}

/// The same activity with only the fields every Discord build takes (no line choice, no links
/// on the text or pictures): sent instead when Discord refuses the full one.
Map<String, dynamic> basicDiscordActivity(Map<String, dynamic> full) {
  final a = Map<String, dynamic>.of(full)
    ..remove('status_display_type')
    ..remove('details_url')
    ..remove('state_url');
  final assets = a['assets'];
  if (assets is Map) {
    a['assets'] = Map<String, dynamic>.of(assets.cast<String, dynamic>())
      ..remove('large_url')
      ..remove('small_url');
  }
  return a;
}

/// A film's or a song's bar: when it began (as if played without a stop) and when it ends.
Map<String, int>? _bar(DateTime at, Duration position, Duration duration) {
  final start = at.subtract(position).millisecondsSinceEpoch;
  if (duration <= Duration.zero) return {'start': start};
  return {'start': start, 'end': start + duration.inMilliseconds};
}

/// "1:12:04 of 2:49:00" (or just where, with no length known).
String _at(Duration position, Duration duration) =>
    duration > Duration.zero ? '${_clock(position)} of ${_clock(duration)}' : _clock(position);

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String? _join(List<String> parts) {
  final kept = [for (final p in parts) if (p.trim().isNotEmpty) p.trim()];
  return kept.isEmpty ? null : kept.join(' · ');
}

String? _clean(String? s) {
  final t = s?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t == null || t.isEmpty ? null : t;
}

/// Discord takes 2 to 128 characters per line: longer is cut with an ellipsis (never through
/// a character made of two), one character gets an invisible second one.
String? fitDiscordText(String? s) {
  var t = _clean(s);
  if (t == null) return null;
  if (t.length > 128) {
    var cut = 127;
    final unit = t.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut--; // the first half of a pair
    t = '${t.substring(0, cut).trimRight()}…';
  }
  if (t.length < 2) t = '$t​';
  return t;
}

/// [url] when it is fit for everyone on Discord to load: https, a name rather than an address,
/// no port, not a home server, and nothing in it that looks like a key or a sign-in. Null
/// otherwise (the VyseTV icon is shown instead).
String? discordImage(String? url) {
  final t = url?.trim();
  if (t == null || t.isEmpty || t.length > 256) return null;
  final u = Uri.tryParse(t);
  if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  if (u.hasPort && u.port != 443) return null;
  final host = u.host.toLowerCase();
  if (host.contains(':') || RegExp(r'^\d+(\.\d+){3}$').hasMatch(host)) return null; // an address
  if (host == 'localhost' || !host.contains('.')) return null;
  for (final home in const ['.local', '.lan', '.home', '.internal', '.localhost', '.home.arpa', '.plex.direct']) {
    if (host.endsWith(home)) return null;
  }
  if (RegExp(r'token|key|auth|sig|session|pass|secret|credential|x-plex|access|login|user', caseSensitive: false).hasMatch(u.query)) return null;
  return t;
}

/// A link on the title or the picture: https and short enough.
String? _url(String? url) {
  final t = url?.trim();
  if (t == null || t.isEmpty || t.length > 256 || !t.startsWith('https://')) return null;
  return t;
}

/// The room's id is never sent as it is.
String _hash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}
