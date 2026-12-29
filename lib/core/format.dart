import 'lang.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Oct 9, 2026
String fmtDate(DateTime d) => tr('{month} {day}, {year}', {'month': fmtMonth(d.month), 'day': d.day, 'year': d.year});

/// Oct (1 is January)
String fmtMonth(int month) => tr(_months[month - 1]);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Mon (1 is Monday)
String fmtWeekday(int weekday) => tr(_weekdays[weekday - 1]);

/// 1h 36m, or "45m / ep" for series.
String fmtRuntime(int minutes, {bool perEpisode = false}) {
  final h = minutes ~/ 60, m = minutes % 60;
  final s = h == 0 ? tr('{m}m', {'m': m}) : (m == 0 ? tr('{h}h', {'h': h}) : tr('{h}h {m}m', {'h': h, 'm': m}));
  return perEpisode ? tr('{runtime} / ep', {'runtime': s}) : s;
}

/// 1.2M, 34K, 950
String fmtCompact(int n) => n >= 1000000
    ? tr('{n}M', {'n': (n / 1000000).toStringAsFixed(1)})
    : n >= 1000
        ? tr('{n}K', {'n': (n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)})
        : '$n';

String fmtMoney(int n) => '\$${fmtCompact(n)}';

/// 40,002
String fmtThousands(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Whether [text] is an id rather than words: hexadecimal digits (and dashes) with a number in
/// them, like `e9ec1f9a6` or a UUID. Some IPTV portals put one where a programme's title or a
/// channel's category goes (a Samsung tester saw `e9ec1f9a6` under every channel), and it is
/// left out wherever such a line is shown.
bool looksLikeId(String text) => RegExp(r'^(?=.*\d)[0-9a-f-]{6,64}$', caseSensitive: false).hasMatch(text.trim());
