// The very first start of VyseTV on a device: which language it opens in, and what is asked once
// (widgets/dialogs/first_run_dialog.dart). A device that already had VyseTV is never asked.
//
// The language is the device's own when that isn't English (someone chose it). A device in
// English says little: many are never changed, so there the country says it. Cloudflare's
// address tells any visitor the country they come from ("loc=DE"); nothing about the person or
// the device is sent, nothing is kept, and without an answer the device's region is used.
//
// Interface and subtitles are picked each on their own: a language VyseTV isn't translated into
// may still have subtitles. What there is nothing for stays English.

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/lang.dart';
import 'app_settings.dart';
import 'net.dart';

/// What is still to be asked at a first start.
enum FirstRunStep { language, sync, nothing }

abstract final class FirstRun {
  // (this device's own: never synced to an account)
  static const _key = 'device.firstRun'; // new, language, sync, done
  static const _laterKey = 'device.firstRun.later'; // when to ask about sync again

  /// How long "Later" is.
  static const later = Duration(days: 3);

  static String _state = 'done';
  static int _askAfter = 0;
  static Future<void> _picked = Future.value();

  /// Whether this is a device's first start: nothing at all was saved here before. Before
  /// anything else of the start reads or saves a setting (main.dart).
  static Future<void> look() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    // (VYSE_FIRST_RUN: a computer's first start again, to see it)
    final again = !kIsWeb && (Platform.environment['VYSE_FIRST_RUN'] ?? '').isNotEmpty;
    _state = again ? 'new' : saved ?? (prefs.getKeys().isEmpty ? 'new' : 'done');
    _askAfter = again ? 0 : prefs.getInt(_laterKey) ?? 0;
    if (_state != saved) await prefs.setString(_key, _state);
  }

  /// Picks the languages on a first start, while the opening plays. Once [Lang] has started.
  static void start() {
    if (_state == 'new') _picked = _pick();
  }

  /// What to ask now, once the languages are picked.
  static Future<FirstRunStep> next() async {
    if (_state == 'done') return FirstRunStep.nothing;
    await _picked;
    return switch (_state) {
      'language' => FirstRunStep.language,
      'sync' when DateTime.now().millisecondsSinceEpoch >= _askAfter => FirstRunStep.sync,
      _ => FirstRunStep.nothing,
    };
  }

  static Future<void> languageAnswered() => _to('sync');
  static Future<void> syncAnswered() => _to('done');

  static Future<void> syncLater() async {
    _askAfter = DateTime.now().add(later).millisecondsSinceEpoch;
    await (await SharedPreferences.getInstance()).setInt(_laterKey, _askAfter);
  }

  static Future<void> _to(String state) async {
    _state = state;
    await (await SharedPreferences.getInstance()).setString(_key, state);
  }

  static Future<void> _pick() async {
    var chosen = _english;
    try {
      chosen = ofDevice(WidgetsBinding.instance.platformDispatcher.locales) ?? ofCountry(await _country() ?? _region());
    } catch (e) {
      debugPrint('First start: $e');
    }
    final ui = Lang.has(chosen.ui) ? chosen.ui : 'en';
    // (signed in or set by hand in the meantime: that stands)
    if (AppSettings.language.value.isEmpty) AppSettings.language.set(ui);
    if (AppSettings.subtitleLanguage.value == AppSettings.subtitleLanguage.fallback) AppSettings.subtitleLanguage.set(chosen.subtitles);
    await _to(AppSettings.language.value == 'en' && AppSettings.subtitleLanguage.value == 'English' ? 'sync' : 'language');
  }

  // ── where from ──

  /// For tests: what asks for the country.
  @visibleForTesting
  static http.Client? debugClient;

  static Future<String?> _country() async {
    try {
      final r = await (debugClient ?? netClient).get(Uri.parse('https://www.cloudflare.com/cdn-cgi/trace')).timeout(const Duration(seconds: 5));
      return r.statusCode == 200 ? countryIn(r.body) : null;
    } catch (_) {
      return null;
    }
  }

  /// The country in Cloudflare's answer; null when it can't tell (XX) or for Tor (T1).
  @visibleForTesting
  static String? countryIn(String trace) {
    final c = RegExp(r'^loc=([A-Z]{2})\s*$', multiLine: true).firstMatch(trace)?[1];
    return c == 'XX' ? null : c;
  }

  static String? _region() => WidgetsBinding.instance.platformDispatcher.locale.countryCode?.toUpperCase();

  // ── which language ──

  static const _english = (ui: 'en', subtitles: 'English');

  /// The first of the device's languages when VyseTV has anything in it; null for English, and
  /// for one there is nothing in.
  @visibleForTesting
  static ({String ui, String subtitles})? ofDevice(List<Locale> locales) {
    final l = locales.firstOrNull;
    if (l == null || l.languageCode == 'en') return null;
    return _language(switch (l.languageCode) {
      'zh' => l.scriptCode == 'Hant' || (l.scriptCode == null && const {'TW', 'HK', 'MO'}.contains(l.countryCode)) ? 'zh-tw' : 'zh',
      'pt' => l.countryCode == 'BR' ? 'pt-br' : 'pt',
      'nb' || 'nn' => 'no',
      'iw' => 'he',
      'in' => 'id',
      'tl' => 'fil',
      final other => other,
    });
  }

  @visibleForTesting
  static ({String ui, String subtitles}) ofCountry(String? country) {
    if (country == null) return _english;
    for (final e in _countries.entries) {
      if (e.value.split(' ').contains(country)) return _language(e.key) ?? _english;
    }
    return _english;
  }

  static ({String ui, String subtitles})? _language(String code) {
    final subtitles = _subtitles[code];
    if (subtitles == null) return null;
    final ui = switch (code) {
      'pt' || 'pt-br' => 'pt_BR',
      'zh-tw' => 'zh',
      _ => code,
    };
    return (ui: Lang.has(ui) ? ui : 'en', subtitles: subtitles);
  }

  /// Each language's name in Settings > Subtitles (`subtitleLanguages`; the test checks them).
  @visibleForTesting
  static Map<String, String> get subtitleNames => _subtitles;
  static const _subtitles = {
    'af': 'Afrikaans', 'am': 'Amharic', 'ar': 'Arabic', 'az': 'Azerbaijani', 'be': 'Belarusian', 'bg': 'Bulgarian', 'bn': 'Bengali',
    'bs': 'Bosnian', 'ca': 'Catalan', 'cs': 'Czech', 'cy': 'Welsh', 'da': 'Danish', 'de': 'German', 'el': 'Greek', 'es': 'Spanish',
    'et': 'Estonian', 'eu': 'Basque', 'fa': 'Persian', 'fi': 'Finnish', 'fil': 'Filipino', 'fr': 'French', 'ga': 'Irish', 'gl': 'Galician',
    'gu': 'Gujarati', 'he': 'Hebrew', 'hi': 'Hindi', 'hr': 'Croatian', 'hu': 'Hungarian', 'hy': 'Armenian', 'id': 'Indonesian',
    'is': 'Icelandic', 'it': 'Italian', 'ja': 'Japanese', 'ka': 'Georgian', 'kk': 'Kazakh', 'km': 'Khmer', 'kn': 'Kannada', 'ko': 'Korean',
    'ku': 'Kurdish', 'lo': 'Lao', 'lt': 'Lithuanian', 'lv': 'Latvian', 'mk': 'Macedonian', 'ml': 'Malayalam', 'mn': 'Mongolian',
    'mr': 'Marathi', 'ms': 'Malay', 'my': 'Burmese', 'ne': 'Nepali', 'nl': 'Dutch', 'no': 'Norwegian', 'pa': 'Punjabi', 'pl': 'Polish',
    'pt': 'Portuguese', 'pt-br': 'Portuguese (Brazil)', 'ro': 'Romanian', 'ru': 'Russian', 'si': 'Sinhala', 'sk': 'Slovak', 'sl': 'Slovenian',
    'so': 'Somali', 'sq': 'Albanian', 'sr': 'Serbian', 'sv': 'Swedish', 'sw': 'Swahili', 'ta': 'Tamil', 'te': 'Telugu', 'th': 'Thai',
    'tr': 'Turkish', 'uk': 'Ukrainian', 'ur': 'Urdu', 'uz': 'Uzbek', 'vi': 'Vietnamese', 'zh': 'Chinese (Simplified)', 'zh-tw': 'Chinese (Traditional)', //
  };

  /// The language most people of a country watch in. Countries not here are English.
  @visibleForTesting
  static Map<String, String> get countries => _countries;
  static const _countries = {
    'ar': 'EG SA AE IQ JO KW LB LY MA MR OM PS QA SD SY TN YE BH DZ',
    'es': 'ES MX AR CO CL PE VE EC GT CU BO DO HN PY SV NI CR PA UY PR GQ',
    'fr': 'FR MC LU SN CI ML BF NE TG BJ GA CG CD CM GN TD CF DJ KM MG HT GP MQ GF RE YT PF NC WF PM BL MF',
    'de': 'DE AT CH LI', 'it': 'IT SM VA', 'nl': 'NL BE SR AW CW', 'pt-br': 'BR', 'pt': 'PT AO MZ CV GW ST TL', 'ru': 'RU KG TJ TM',
    'tr': 'TR', 'pl': 'PL', 'cs': 'CZ', 'sk': 'SK', 'hu': 'HU', 'ro': 'RO MD', 'bg': 'BG', 'el': 'GR CY', 'uk': 'UA', 'be': 'BY',
    'sr': 'RS ME', 'hr': 'HR', 'bs': 'BA', 'sl': 'SI', 'mk': 'MK', 'sq': 'AL XK', 'sv': 'SE AX', 'no': 'NO SJ', 'da': 'DK FO GL', 'fi': 'FI',
    'is': 'IS', 'et': 'EE', 'lv': 'LV', 'lt': 'LT', 'ca': 'AD', 'he': 'IL', 'fa': 'IR AF', 'hi': 'IN', 'ur': 'PK', 'bn': 'BD', 'si': 'LK',
    'ne': 'NP', 'id': 'ID', 'ms': 'MY BN', 'vi': 'VN', 'th': 'TH', 'km': 'KH', 'lo': 'LA', 'my': 'MM', 'fil': 'PH', 'ja': 'JP', 'ko': 'KR KP',
    'zh': 'CN', 'zh-tw': 'TW HK MO', 'mn': 'MN', 'kk': 'KZ', 'uz': 'UZ', 'az': 'AZ', 'hy': 'AM', 'ka': 'GE', 'am': 'ET', 'so': 'SO', 'sw': 'TZ', //
  };

  @visibleForTesting
  static void debugSet(String state, {int askAfter = 0}) {
    _state = state;
    _askAfter = askAfter;
    _picked = Future.value();
  }

  @visibleForTesting
  static String get debugState => _state;
}
