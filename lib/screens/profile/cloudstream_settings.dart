part of 'profile_page.dart';

// ───────────────────────── CloudStream extensions ─────────────────────────
//
// Settings → Addons: turning CloudStream support on and off (its engine is a download:
// lib/data/sources/cloudstream/cs_setup.dart), and picking the extensions of a CloudStream
// repository. A repository can list hundreds, so nothing is on until you pick it; which you picked
// is kept with the repository and synced, the files are each device's own.

const _cloudStreamOkKey = 'cloudstream.accepted';

/// What an extension is, said once on each device before the first one can run. True: go on.
Future<bool> _cloudStreamOk(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_cloudStreamOkKey) == true) return true;
  if (!context.mounted) return false;
  final yes = await showVyseDialog<bool>(context: context, builder: (_) => const _CloudStreamNotice()) ?? false;
  if (yes) await prefs.setBool(_cloudStreamOkKey, true);
  return yes;
}

class _CloudStreamNotice extends StatelessWidget {
  const _CloudStreamNotice();

  static List<String> get _points => [
    tr('An extension is a program written by someone else. On this device it can do what VyseTV itself can do, such as reading your files and going online.'),
    tr('VyseTV does not check extensions and does not come with any. Only add repositories you trust.'),
    tr('An extension runs only after you pick it, and its sites see your IP address.'),
  ];

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Before you use extensions'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, p) in _points.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: ownText(p, style: TextStyle(fontSize: 14, color: i == 0 ? VyseColors.text : VyseColors.textDim, height: 1.4)),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
      TextButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(tr('I understand'), style: TextStyle(fontWeight: FontWeight.w800, color: VyseColors.accent)),
      ),
    ],
  );
}

String _megabytes(int bytes) => tr('{n} MB', {'n': (bytes / 1e6).round()});

Future<String?> _pickCloudStreamEngineFile(BuildContext context) async {
  try {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return await const MethodChannel('vyse/files').invokeMethod<String>('pickBook');
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      return await const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {
        'title': tr('Choose CloudStream engine pack (.zip)'),
        'pattern': '*.zip',
        'patternName': 'CloudStream engine (*.zip)',
      });
    }
  } catch (e) {
    if (context.mounted) {
      showToast(context, ownText('$e', style: const TextStyle(fontSize: 13)), icon: Icons.error_outline_rounded);
    }
  }
  return null;
}

/// Settings → Addons → CloudStream extensions.
class _CloudStreamSection extends StatelessWidget {
  const _CloudStreamSection();

  Future<void> _turnOn(BuildContext context) async {
    if (await _cloudStreamOk(context)) await CsSetup.turnOn();
  }

  Future<void> _installFile(BuildContext context) async {
    if (!await _cloudStreamOk(context) || !context.mounted) return;
    final path = await _pickCloudStreamEngineFile(context);
    if (path == null || path.isEmpty) return;
    await CsSetup.installLocal(path);
  }

  Future<void> _remove(BuildContext context) async {
    final yes = await showVyseDialog<bool>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Remove the CloudStream engine?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: Text(
          tr('This frees its space on this device. Your repositories and the extensions you picked stay, and turning it on again downloads the engine again.'),
          style: TextStyle(color: VyseColors.textDim, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Remove'), style: const TextStyle(color: _danger, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (yes == true) await CsSetup.turnOff(remove: true);
  }

  Future<void> _borrow(BuildContext context) async {
    if (!await _cloudStreamOk(context) || !context.mounted) return;
    final who = await showVyseDialog<CsLender>(context: context, builder: (_) => const _LenderDialog());
    if (who != null) await CsBorrow.use(who);
  }

  Widget _section(List<Widget> children) => _Section(
    title: tr('CloudStream extensions'),
    subtitle: tr("Finds sources with extensions made for the CloudStream app. Paste a repository's link or its short code above. VyseTV comes with none."),
    children: children,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([CsSetup.status, CsBorrow.from, CsLend.on]),
    builder: (context, _) {
      final s = CsSetup.status.value;
      if (CsBorrow.from.value case final who?) {
        return _section([
          _Row(
            title: tr('Using the engine of {name}', {'name': who.name}),
            subtitle: tr('Extensions run there, and only those picked there too. It has to be on, with VyseTV open, on the same network.'),
            below: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _SmallButton(label: tr('Extension log'), icon: Icons.receipt_long_rounded, onTap: () => unawaited(_showPluginLog(context))),
                _SmallButton(label: tr('Stop using it'), icon: Icons.link_off_rounded, onTap: () => unawaited(CsBorrow.use(null))),
              ],
            ),
          ),
        ]);
      }
      final another = _SmallButton(label: tr("Use another device's engine"), icon: Icons.devices_rounded, onTap: () => unawaited(_borrow(context)));
      if (!CsSetup.supported) {
        return _section([
          _Row(
            title: tr('This device can not run extensions itself'),
            subtitle: tr('It can use the engine of a computer or an Android device at home that has VyseTV: turn CloudStream extensions on there, and share them with your other devices.'),
            below: Align(alignment: AlignmentDirectional.centerStart, child: another),
          ),
        ]);
      }
      final hasRemote = CsSetup.hasRemoteList;
      final (String title, String about) = switch (s.stage) {
        CsStage.off => (
          tr('Turned off'),
          hasRemote
              ? tr('Turning it on downloads the engine that runs extensions, once. Until then nothing of it is on this device.')
              : tr('This custom build has no remote engine server configured. Install an engine pack (.zip or engine.apk) from this device, or use another device\'s engine over LAN.'),
        ),
        CsStage.looking => (tr('Looking for the engine…'), ''),
        CsStage.downloading => (tr('Downloading the engine'), tr('{done} of {size}', {'done': _megabytes((s.size * s.progress).round()), 'size': _megabytes(s.size)})),
        CsStage.unpacking => (tr('Setting it up…'), ''),
        CsStage.on => (
          tr('Turned on'),
          [
            tr('Engine {version}', {'version': s.version}),
            if (s.used > 0) tr('{size} on this device', {'size': _megabytes(s.used)}),
            tr('Add a CloudStream repository in Installed, then pick its extensions'),
          ].join(' · '),
        ),
      };
      final installFileBtn = _SmallButton(
        label: tr('Install engine file'),
        icon: Icons.folder_open_rounded,
        primary: !hasRemote,
        onTap: () => unawaited(_installFile(context)),
      );
      return _section([
          _Row(
            title: title,
            subtitleWidget: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (about.isNotEmpty) ownText(about, style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35)),
                if (s.error case final why?) ...[
                  const SizedBox(height: 4),
                  ownText(why, style: const TextStyle(fontSize: 13, color: _danger, height: 1.35)),
                ],
                if (s.stage == CsStage.downloading || s.stage == CsStage.unpacking) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: s.stage == CsStage.downloading ? s.progress : null, minHeight: 4, borderRadius: BorderRadius.circular(999)),
                ],
              ],
            ),
            trailing: switch (s.stage) {
              CsStage.off => hasRemote ? _SmallButton(label: tr('Turn on'), icon: Icons.download_rounded, primary: true, onTap: () => unawaited(_turnOn(context))) : null,
              CsStage.on => null,
              _ => _SmallButton(label: tr('Cancel'), icon: Icons.close_rounded, onTap: CsSetup.cancel),
            },
            below: s.stage == CsStage.off
                ? Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!hasRemote) _SmallButton(label: tr('Turn on'), icon: Icons.power_settings_new_rounded, onTap: () => unawaited(_turnOn(context))),
                      installFileBtn,
                      another,
                    ],
                  )
                : s.stage != CsStage.on
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (hasRemote) _SmallButton(label: tr('Check for a newer engine'), icon: Icons.refresh_rounded, onTap: () => unawaited(CsSetup.turnOn(update: true))),
                      _SmallButton(label: tr('Replace engine file'), icon: Icons.folder_open_rounded, onTap: () => unawaited(_installFile(context))),
                      _SmallButton(label: tr('Extension log'), icon: Icons.receipt_long_rounded, onTap: () => unawaited(_showPluginLog(context))),
                      _SmallButton(label: tr('Turn off'), icon: Icons.power_settings_new_rounded, onTap: () => unawaited(CsSetup.turnOff())),
                      _SmallButton(label: tr('Remove'), icon: Icons.delete_outline_rounded, danger: true, onTap: () => unawaited(_remove(context))),
                    ],
                  ),
          ),
          if (s.stage == CsStage.on)
            _Row(
              title: tr('Share it with your other devices'),
              subtitle: tr('TVs and phones paired with this device in LAN Sync can then search with the extensions you picked here, while VyseTV is open on it. Nothing else of this device is shared.'),
              trailing: _Switch(value: CsLend.on.value, onChanged: (v) => unawaited(CsLend.set(v))),
            ),
        ]);
    },
  );
}

/// The paired devices that share their engine, to pick one.
class _LenderDialog extends StatefulWidget {
  const _LenderDialog();

  @override
  State<_LenderDialog> createState() => _LenderDialogState();
}

class _LenderDialogState extends State<_LenderDialog> {
  late Future<List<CsLender>> _found = CsBorrow.find();

  @override
  Widget build(BuildContext context) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr("Use another device's engine"), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 460,
      child: FutureBuilder<List<CsLender>>(
        future: _found,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 80, child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))));
          }
          final found = snap.data ?? const <CsLender>[];
          if (found.isEmpty) {
            return Text(
              CsBorrow.node.config.value.paired
                  ? tr('No paired device shares its engine now. On the other device, open VyseTV, turn CloudStream extensions on in Settings › Sources › Addons and switch on sharing there.')
                  : tr('Pair this device with the other one first, under LAN Sync in Settings. Then switch on sharing on the other device, in Settings › Sources › Addons.'),
              style: TextStyle(fontSize: 14, color: VyseColors.textDim, height: 1.4),
            );
          }
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, d) in found.indexed)
                  Pressable(
                    onTap: () => Navigator.pop(context, d),
                    autofocus: i == 0,
                    builder: (context, hovered, _) => Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(14),
                      decoration: Look.box(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
                      child: Row(
                        children: [
                          Icon(Icons.devices_rounded, size: 20, color: VyseColors.textDim),
                          const SizedBox(width: 12),
                          Expanded(child: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      TextButton(onPressed: () => setState(() => _found = CsBorrow.find()), child: Text(tr('Look again'))),
    ],
  );
}

/// The extensions of CloudStream repository [a], to pick from.
Future<void> _showExtensions(BuildContext context, Addon a) => showVyseDialog<void>(
  context: context,
  builder: (ctx) => VyseAlertDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(tr('Extensions of {name}', {'name': a.name}), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 480, child: _ExtensionList(addon: a)),
    actions: [_SmallButton(label: tr('Done'), icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _ExtensionList extends StatefulWidget {
  const _ExtensionList({required this.addon});
  final Addon addon;

  @override
  State<_ExtensionList> createState() => _ExtensionListState();
}

class _ExtensionListState extends State<_ExtensionList> {
  late final Future<PluginRepoInfo> _info = () async {
    final url = widget.addon.manifestUrl;
    return await PluginRepos.local(url) ?? await PluginRepos.install(url);
  }();
  late final Set<String> _picked = {...widget.addon.picked};
  final _query = TextEditingController();

  /// The language shown alone; null: every one.
  String? _lang;

  /// Being downloaded and opened for the first time, and what went wrong with it.
  final _busy = <String>{};
  final _wrong = <String, String>{};
  final _hasSettings = <String>{};

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _save() => Addons.setBrowse(
    widget.addon,
    [for (final id in Addons.list.value.where((a) => a.manifestUrl == widget.addon.manifestUrl).firstOrNull?.browse ?? const <String>[]) if (_picked.contains(id)) id],
    picked: [..._picked],
  );

  Future<void> _flip(PluginEntry p) async {
    if (_busy.contains(p.id)) return;
    if (_picked.contains(p.id)) {
      setState(() {
        _picked.remove(p.id);
        _wrong.remove(p.id);
      });
      return _save();
    }
    if (p.cs!.down || !await _cloudStreamOk(context) || !mounted) return;
    setState(() {
      _picked.add(p.id);
      _wrong.remove(p.id);
    });
    await _save();
    if (!CsHost.ready || !mounted) return;
    // opened once now: a file that isn't right, or doesn't run here, says so where it was picked
    setState(() => _busy.add(p.id));
    try {
      final x = await PluginRepos.csOpen(widget.addon.manifestUrl, p.id, describe: true);
      if (x.open.hasSettings) _hasSettings.add(p.id);
      await _save(); // (with the rows it has)
    } catch (e) {
      _wrong[p.id] = e is FormatException ? e.message : tr('It does not open here ({e}).', {'e': '$e'.split('\n').first});
    }
    if (mounted) setState(() => _busy.remove(p.id));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PluginRepoInfo>(
    future: _info,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Text(tr("Couldn't read its extensions: {error}", {'error': snap.error}), textAlign: TextAlign.center, style: TextStyle(color: VyseColors.textDim)),
        );
      }
      final info = snap.data;
      if (info == null) return const Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)));
      final count = <String, int>{};
      for (final p in info.plugins) {
        if (p.lang.isNotEmpty) count[p.lang] = (count[p.lang] ?? 0) + 1;
      }
      final langs = (count.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map((e) => e.key).toList();
      final words = _query.text.trim().toLowerCase();
      final shown = [
        for (final p in info.plugins)
          if ((_lang == null || p.lang == _lang) && (words.isEmpty || '${p.name} ${p.note} ${p.lang} ${p.cs?.tvTypes.join(' ')}'.toLowerCase().contains(words))) p,
      ];
      // those you picked first, then as listed; what is down last
      int place(PluginEntry p) => widget.addon.picked.contains(p.id) ? 0 : (p.cs?.down == true ? 2 : 1);
      final order = {for (final (i, p) in shown.indexed) p.id: i};
      shown.sort((a, b) => place(a) != place(b) ? place(a) - place(b) : order[a.id]! - order[b.id]!);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            CsHost.ready
                ? tr('Pick the ones you want. Each is downloaded when you pick it and looks for sources from then on.')
                : tr('CloudStream support is off on this device, so nothing here runs until you turn it on in Settings › Sources › Addons. What you pick is kept.'),
            style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _query,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tr('Search by name, language or kind'),
              hintStyle: TextStyle(color: VyseColors.textFaint),
              isDense: true,
              filled: true,
              fillColor: VyseColors.ink.withValues(alpha: .05),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              prefixIcon: Icon(Icons.search_rounded, size: 18, color: VyseColors.textDim),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
          if (langs.length > 1) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: DpadRail(
                wholeLine: true, // (two short buttons over rows as wide as the page)
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final l in <String?>[null, ...langs]) ...[
                      _LangChip(label: l == null ? tr('All') : subs.languageName(l), on: _lang == l, onTap: () => setState(() => _lang = l)),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: shown.isEmpty
                ? Center(child: Text(tr('No extension matches that.'), style: TextStyle(color: VyseColors.textDim)))
                : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) => _ExtensionRow(
                      key: ValueKey(shown[i].id),
                      entry: shown[i],
                      on: _picked.contains(shown[i].id),
                      busy: _busy.contains(shown[i].id),
                      wrong: _wrong[shown[i].id],
                      settings: _hasSettings.contains(shown[i].id),
                      first: i == 0,
                      onTap: () => unawaited(_flip(shown[i])),
                    ),
                  ),
          ),
        ],
      );
    },
  );
}

class _LangChip extends StatelessWidget {
  const _LangChip({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    railEntry: on,
    focusRadius: 17,
    builder: (context, hovered, _) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 13),
      alignment: Alignment.center,
      decoration: Look.box(borderRadius: BorderRadius.circular(17), color: on ? VyseColors.accent.withValues(alpha: .18) : Colors.white.withValues(alpha: hovered ? .12 : .06)),
      child: ownText(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? VyseColors.accent : VyseColors.text)),
    ),
  );
}

/// One extension: the whole row is its switch (one stop for a remote).
class _ExtensionRow extends StatelessWidget {
  const _ExtensionRow({super.key, required this.entry, required this.on, required this.busy, required this.wrong, required this.settings, required this.first, required this.onTap});
  final PluginEntry entry;
  final bool on, busy, settings, first;
  final String? wrong;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = entry;
    final down = p.cs?.down ?? false;
    final kinds = [
      if (p.types.contains('movie')) tr('Movies'),
      if (p.types.contains('anime')) tr('Anime') else if (p.types.contains('tv')) tr('Series'),
      if (p.types.contains('live')) tr('Live TV'),
    ];
    final what = [
      if (down) tr('Not working, says its maker'),
      if (p.cs?.status == 2) tr('Slow'),
      if (p.cs?.status == 3) tr('Test version'),
      if (p.isAdult) '18+',
      if (p.lang.isNotEmpty) subs.languageName(p.lang),
      ...kinds,
    ].join(' · ');
    final note = wrong ?? (settings ? tr('It has settings of its own, which VyseTV can not show yet.') : p.note);
    return Pressable(
      onTap: onTap,
      autofocus: first,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 10),
        decoration: Look.box(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
        child: Opacity(
          opacity: down ? .5 : 1,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox.square(
                  dimension: 34,
                  child: p.iconUrl.isEmpty
                      ? _Initial(p.name)
                      : CachedNetworkImage(imageUrl: p.iconUrl, fit: BoxFit.cover, memCacheWidth: 96, errorWidget: (_, _, _) => _Initial(p.name)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ownText(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                    if (what.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      ownText(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                    ],
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      ownText(note, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: wrong != null ? _danger : VyseColors.textFaint, height: 1.3)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (busy)
                const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              else if (!down || on)
                ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
            ],
          ),
        ),
      ),
    );
  }
}
