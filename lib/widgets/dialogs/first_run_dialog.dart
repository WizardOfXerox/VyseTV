import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/look.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/first_run.dart';
import '../../data/subtitles/whisper_sync.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../liquid.dart';

/// A first start's questions, one box after the other: the languages picked, then sync of the
/// subtitles. Each comes up only over the app's own pages (not over a player or another box), and
/// takes a remote's focus on the button that moves things on. No more than once a run.
Future<void> askFirstRun() async {
  if (_asking) return;
  _asking = true;
  try {
    for (var i = 0; i < 2; i++) {
      final step = await FirstRun.next();
      if (step == FirstRunStep.nothing) return;
      if (step == FirstRunStep.sync && !_syncOffered) return await FirstRun.syncAnswered();
      if (step == FirstRunStep.language) {
        // (what the language calls itself, for the box)
        try {
          await Lang.findNames();
        } catch (_) {}
      }
      // (words that just changed language are drawn, and nothing else is open)
      do {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      } while (rootNavigatorKey.currentState?.canPop() ?? true);
      final context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      await showVyseDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: .6),
        builder: (_) => step == FirstRunStep.language ? const _LanguageBox() : const _SyncBox(),
      );
      if (step == FirstRunStep.sync) return;
    }
  } finally {
    _asking = false;
  }
}

bool _asking = false;

/// For tests: whether this device can hear words, whatever the machine they run on.
@visibleForTesting
bool? debugSyncOffered;
bool get _syncOffered => debugSyncOffered ?? whisperOffered;

/// The box both use: an icon, a title, what it says, and its buttons under each other, so long
/// words fit in any language on a phone.
class _Box extends StatelessWidget {
  const _Box({super.key, required this.icon, required this.title, required this.children, this.canPop = false, this.onBack});
  final IconData icon;
  final String title;
  final List<Widget> children;
  final bool canPop;

  /// Back pressed while the box stays: an answer of its own, or nothing.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 520, short = size.height < 620;
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) onBack?.call();
      },
      child: VyseDialog(
        backgroundColor: VyseColors.surfaceHi,
        insetPadding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(narrow ? 22 : 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // (a TV's or a sideways phone's height is for the words and the buttons)
                if (!short)
                  Align(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: Look.box(color: VyseColors.accent.withValues(alpha: .16), borderRadius: BorderRadius.circular(20)),
                      child: Icon(icon, size: 28, color: VyseColors.accent),
                    ),
                  ),
                if (!short) const SizedBox(height: 16),
                Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 21, height: leading(1.2), fontWeight: FontWeight.w800, letterSpacing: tracking(-.4))),
                const SizedBox(height: 10),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: VyseColors.textDim, height: 1.5));
}

/// A button as wide as the box. [english]: the same in English, over the interface's own words,
/// for someone who can't read those.
class _Answer extends StatelessWidget {
  const _Answer({required this.label, required this.onTap, this.main = false, this.english});
  final String label;
  final String? english;
  final VoidCallback onTap;
  final bool main;

  @override
  Widget build(BuildContext context) {
    const shape = StadiumBorder();
    const pad = EdgeInsets.symmetric(horizontal: 18, vertical: 12);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ownText(english ?? label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
        if (english != null && english != label) ownText(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: main
          ? DpadStart(
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent, shape: shape, padding: pad),
                onPressed: onTap,
                child: words,
              ),
            )
          : TextButton(
              style: TextButton.styleFrom(foregroundColor: VyseColors.text, backgroundColor: VyseColors.ink.withValues(alpha: .07), shape: shape, padding: pad),
              onPressed: onTap,
              child: words,
            ),
    );
  }
}

/// The languages picked for this device, and the way back to English.
class _LanguageBox extends StatefulWidget {
  const _LanguageBox();

  @override
  State<_LanguageBox> createState() => _LanguageBoxState();
}

class _LanguageBoxState extends State<_LanguageBox> {
  bool _answered = false;

  void _answer({bool interface = false, bool subtitles = false}) {
    if (_answered) return;
    _answered = true;
    if (interface) AppSettings.language.set('en');
    if (subtitles) AppSettings.subtitleLanguage.set('English');
    unawaited(FirstRun.languageAnswered());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final translated = Lang.code.value != 'en';
    final subtitles = AppSettings.subtitleLanguage.value;
    final other = subtitles != 'English';
    final name = Lang.languages.value.where((l) => l.code == Lang.code.value).firstOrNull?.name ?? Lang.code.value;
    String both(String Function() make) => Lang.inEnglish(make);
    return _Box(
      icon: Icons.translate_rounded,
      title: tr('Welcome to VyseTV'),
      onBack: _answer,
      children: [
        _Words(tr('These languages were picked for you. You can change them any time in Settings.')),
        const SizedBox(height: 14),
        _Picked(Icons.web_asset_rounded, tr('Interface'), name),
        _Picked(Icons.subtitles_rounded, tr('Subtitles'), tr(subtitles)),
        const SizedBox(height: 10),
        _Answer(label: tr('Keep these'), main: true, onTap: _answer),
        if (translated)
          _Answer(
            label: other ? tr('Switch to English, keep {language} subtitles', {'language': tr(subtitles)}) : tr('Switch to English'),
            english: both(() => other ? tr('Switch to English, keep {language} subtitles', {'language': subtitles}) : tr('Switch to English')),
            onTap: () => _answer(interface: true),
          ),
        if (other)
          _Answer(
            label: tr('English for everything'),
            english: both(() => tr('English for everything')),
            onTap: () => _answer(interface: true, subtitles: true),
          ),
      ],
    );
  }
}

class _Picked extends StatelessWidget {
  const _Picked(this.icon, this.what, this.language);
  final IconData icon;
  final String what, language;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: Look.box(color: VyseColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        Icon(icon, size: 19, color: VyseColors.textDim),
        const SizedBox(width: 10),
        Text(what, style: TextStyle(fontSize: 13.5, color: VyseColors.textDim)),
        const SizedBox(width: 10),
        Expanded(child: ownText(language, textAlign: TextAlign.end, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
      ],
    ),
  );
}

enum _Sync { ask, getting, ready, failed }

/// Subtitles in time by themselves? Yes gets the speech model right here, and the box stays until
/// it is on the device (or couldn't be had).
class _SyncBox extends StatefulWidget {
  const _SyncBox();

  @override
  State<_SyncBox> createState() => _SyncBoxState();
}

class _SyncBoxState extends State<_SyncBox> {
  final _models = WhisperModels.instance;
  _Sync _at = _Sync.ask;

  Future<void> _yes() async {
    if (_at == _Sync.getting) return;
    setState(() => _at = _Sync.getting);
    var got = false;
    try {
      got = await _models.download();
    } catch (_) {}
    if (got) {
      AppSettings.autoSyncSubtitles.set(true);
      AppSettings.subtitleSyncAi.set(true);
      unawaited(FirstRun.syncAnswered());
    }
    if (mounted) setState(() => _at = got ? _Sync.ready : _Sync.failed);
  }

  void _no() {
    AppSettings.autoSyncSubtitles.set(false);
    unawaited(FirstRun.syncAnswered());
    Navigator.of(context).pop();
  }

  void _later() {
    unawaited(FirstRun.syncLater());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final size = WhisperModel.forDevice.size;
    return switch (_at) {
      _Sync.ask => _Box(
        key: const ValueKey('ask'),
        icon: Icons.subtitles_rounded,
        title: tr('Keep subtitles in time automatically?'),
        onBack: _later,
        children: [
          _Words(tr('VyseTV can listen to what is said and line the subtitles up with it. This needs a {size} download, once. Everything stays on this device.', {'size': size})),
          const SizedBox(height: 14),
          _Answer(label: tr('Yes'), main: true, onTap: () => unawaited(_yes())),
          _Answer(label: tr('No'), onTap: _no),
          _Answer(label: tr('Later'), onTap: _later),
        ],
      ),
      _Sync.getting => _Box(
        key: const ValueKey('getting'),
        icon: Icons.downloading_rounded,
        title: tr('Download started'),
        children: [
          _Words(tr('Keep VyseTV open until it is done. This happens only once.')),
          const SizedBox(height: 20),
          ListenableBuilder(
            listenable: Listenable.merge([_models.progress, _models.status]),
            builder: (context, _) {
              final done = _models.progress.value ?? 0;
              return Column(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: done > 0 ? done : null,
                      minHeight: 7,
                      backgroundColor: VyseColors.ink.withValues(alpha: .08),
                      color: VyseColors.accent,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ownText(
                    _models.status.value ?? '',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: VyseColors.textDim, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      _Sync.ready => _Box(
        key: const ValueKey('ready'),
        icon: Icons.check_rounded,
        title: tr('All set'),
        canPop: true,
        children: [
          _Words(tr('Subtitles you pick now line themselves up. You can turn this off in Settings.')),
          const SizedBox(height: 14),
          _Answer(label: tr('Done'), main: true, onTap: () => Navigator.of(context).pop()),
        ],
      ),
      _Sync.failed => _Box(
        key: const ValueKey('failed'),
        icon: Icons.cloud_off_rounded,
        title: tr("The download didn't finish"),
        onBack: _later,
        children: [
          _Words(_models.status.value ?? tr('no connection')),
          const SizedBox(height: 14),
          _Answer(label: tr('Try again'), main: true, onTap: () => unawaited(_yes())),
          _Answer(label: tr('Later'), onTap: _later),
        ],
      ),
    };
  }
}
