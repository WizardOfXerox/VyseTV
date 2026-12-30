part of 'profile_page.dart';

// ───────────────────────── AI Translation ─────────────────────────
//
// Settings → AI Translation: configures multi-provider AI & neural machine
// translation (Google Translate, Gemini, OpenAI/compatible, OpenRouter,
// DeepSeek, Mistral, NVIDIA NIM, Ollama) for Novel chapters, Manga vision
// bubble overlays, and synopses. API keys live in platform secure storage;
// preferences and glossary swap per profile (`ai_trans.*`).

class _AiTranslationTab extends StatefulWidget {
  const _AiTranslationTab();

  @override
  State<_AiTranslationTab> createState() => _AiTranslationTabState();
}

class _AiTranslationTabState extends State<_AiTranslationTab> {
  final _keyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _ggufPathCtrl = TextEditingController();
  final _kosyncUrlCtrl = TextEditingController();
  final _kosyncUserCtrl = TextEditingController();
  final _kosyncPassCtrl = TextEditingController();
  static const _kosyncStorage = FlutterSecureStorage();
  static const _kosyncSecKey = 'vyse.kosync.pass';
  String? _kosyncStatus;

  bool _showKey = false;
  bool _testing = false;
  String? _statusMsg;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    _syncControllers();
    unawaited(AiQuotaGuard.load().then((_) {
      if (mounted) setState(() {});
    }));
    unawaited(_loadKosync());
    unawaited(LocalModelManager.instance.refresh().then((_) {
      if (mounted) {
        _ggufPathCtrl.text = LocalModelManager.instance.activePath.value;
      }
    }));
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    _urlCtrl.dispose();
    _promptCtrl.dispose();
    _ggufPathCtrl.dispose();
    _kosyncUrlCtrl.dispose();
    _kosyncUserCtrl.dispose();
    _kosyncPassCtrl.dispose();
    super.dispose();
  }

  void _syncControllers() {
    final p = AiTranslationSettings.provider.value;
    _keyCtrl.text = AiTranslationSettings.apiKeyFor(p);
    _modelCtrl.text = AiTranslationSettings.modelFor(p);
    _urlCtrl.text = AiTranslationSettings.baseUrlFor(p);
    _promptCtrl.text = AiTranslationSettings.customPrompt.value;
    _ggufPathCtrl.text = LocalModelManager.instance.activePath.value;
    _statusMsg = null;
  }

  Future<void> _selectProvider(TranslationProvider p) async {
    await AiTranslationSettings.setProvider(p);
    if (!mounted) return;
    setState(_syncControllers);
  }

  Future<void> _saveProviderConfig() async {
    final p = AiTranslationSettings.provider.value;
    await Future.wait([
      AiTranslationSettings.setApiKey(p, _keyCtrl.text),
      AiTranslationSettings.setModel(p, _modelCtrl.text),
      AiTranslationSettings.setBaseUrl(p, _urlCtrl.text),
    ]);
    if (!mounted) return;
    setState(() {
      _statusOk = true;
      _statusMsg = tr('{label} settings saved.', {'label': p.label});
    });
  }

  Future<void> _runTest() async {
    final p = AiTranslationSettings.provider.value;
    if (_testing) return;
    setState(() {
      _testing = true;
      _statusMsg = null;
    });
    try {
      await _saveProviderConfig();
      final out = await AiTranslationService.instance.testConnection(
        provider: p,
        apiKey: _keyCtrl.text,
        model: _modelCtrl.text,
        baseUrl: _urlCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _statusOk = true;
        _statusMsg = tr('Connected ({label}): "Hello world" → "{out}"', {'label': p.label, 'out': out});
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusMsg = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _addGlossaryDialog() async {
    final srcCtrl = TextEditingController();
    final dstCtrl = TextEditingController();
    final added = await showVyseDialog<GlossaryEntry>(
      context: context,
      builder: (ctx) => VyseAlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(tr('Add a term'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: srcCtrl,
              decoration: InputDecoration(labelText: tr('Term or name'), hintText: tr('鬼滅の刃, Sung Jin-Woo')),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: dstCtrl,
              decoration: InputDecoration(labelText: tr('Always translated as'), hintText: tr('Demon Slayer')),
            ),
          ],
        ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('Cancel'))),
          TextButton(
            onPressed: () {
              final s = srcCtrl.text.trim();
              final d = dstCtrl.text.trim();
              if (s.isEmpty || d.isEmpty) return;
              Navigator.of(ctx).pop(GlossaryEntry(source: s, target: d));
            },
            child: Text(tr('Add'), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    srcCtrl.dispose();
    dstCtrl.dispose();
    if (added != null) {
      await AiTranslationSettings.addGlossaryEntry(added.source, added.target);
    }
  }

  Future<void> _loadKosync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final url = prefs.getString('kosync.url') ?? 'https://sync.koreader.rocks';
      final user = prefs.getString('kosync.user') ?? '';
      var pass = '';
      try {
        pass = await _kosyncStorage.read(key: _kosyncSecKey) ?? '';
      } catch (_) {}
      if (!mounted) return;
      _kosyncUrlCtrl.text = url;
      _kosyncUserCtrl.text = user;
      _kosyncPassCtrl.text = pass;
    } catch (_) {}
  }

  Future<void> _saveKosync() async {
    final url = _kosyncUrlCtrl.text.trim().isEmpty ? 'https://sync.koreader.rocks' : _kosyncUrlCtrl.text.trim();
    final user = _kosyncUserCtrl.text.trim();
    final pass = _kosyncPassCtrl.text;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('kosync.url', url);
      await prefs.setString('kosync.user', user);
      try {
        await _kosyncStorage.write(key: _kosyncSecKey, value: pass);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _kosyncStatus = user.isEmpty ? 'Saved (disabled)' : 'Saved');
    } catch (e) {
      if (mounted) setState(() => _kosyncStatus = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AiTranslationSettings.provider,
        AiTranslationSettings.targetLanguage,
        AiTranslationSettings.sourceLanguage,
        AiTranslationSettings.stylePreset,
        AiTranslationSettings.novelViewMode,
        AiTranslationSettings.autoTranslateNovels,
        AiTranslationSettings.showMangaOverlay,
        AiTranslationSettings.glossary,
        AiTranslationSettings.temperature,
        AiTranslationSettings.configRevision,
      ]),
      builder: (context, _) {
        final active = AiTranslationSettings.provider.value;
        final gloss = AiTranslationSettings.glossary.value;
        final keyed = active != TranslationProvider.google && active != TranslationProvider.localGguf;
        final target = kTranslationLanguages.any((l) => l.code == AiTranslationSettings.targetLanguage.value) ? AiTranslationSettings.targetLanguage.value : 'en';
        final temperature = AiTranslationSettings.temperature.value.clamp(0.0, 1.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Section(
              title: tr('Engine'),
              subtitle: tr('Google Translate is free and needs no key. Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, NVIDIA or your own Ollama read whole chapters in context, and those marked Vision read manga speech bubbles.'),
              children: [
                _Row(
                  title: active.label,
                  subtitle: tr(active.subtitle),
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in TranslationProvider.values)
                        _fitChip(FilterChipPill(label: p.supportsVision ? tr('{label} · Vision', {'label': p.label}) : p.label, selected: p == active, onTap: () => _selectProvider(p))),
                    ],
                  ),
                ),
                if (active == TranslationProvider.localGguf)
                  _Row(
                    title: tr('Model on this device'),
                    below: _OfflineGgufSection(
                      pathCtrl: _ggufPathCtrl,
                      onStatus: (ok, msg) => setState(() {
                        _statusOk = ok;
                        _statusMsg = msg;
                      }),
                    ),
                  )
                else if (keyed) ...[
                  _Row(
                    title: active.requiresKey ? tr('API key') : tr('API key (if it needs one)'),
                    subtitle: tr('Kept in this device\'s keychain'),
                    below: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _keyCtrl,
                          obscureText: !_showKey,
                          autocorrect: false,
                          enableSuggestions: false,
                          cursorColor: VyseColors.accent,
                          decoration: InputDecoration(hintText: tr('Paste the key'), hintStyle: TextStyle(color: VyseColors.textFaint)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SmallButton(label: _showKey ? tr('Hide') : tr('Show'), onTap: () => setState(() => _showKey = !_showKey)),
                    ]),
                  ),
                  _Row(
                    title: tr('Model'),
                    subtitle: tr('Left empty: {defaultModel}', {'defaultModel': active.defaultModel}),
                    below: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextField(
                        controller: _modelCtrl,
                        autocorrect: false,
                        cursorColor: VyseColors.accent,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(hintText: active.defaultModel, hintStyle: TextStyle(color: VyseColors.textFaint)),
                      ),
                      if (active.suggestedModels.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final m in active.suggestedModels)
                              _fitChip(FilterChipPill(label: m, selected: _modelCtrl.text == m, onTap: () => setState(() => _modelCtrl.text = m))),
                          ],
                        ),
                      ],
                    ]),
                  ),
                  _Row(
                    title: tr('Address'),
                    subtitle: tr('Where its API answers'),
                    below: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _urlCtrl,
                          autocorrect: false,
                          keyboardType: TextInputType.url,
                          cursorColor: VyseColors.accent,
                          decoration: InputDecoration(hintText: active.defaultBaseUrl, hintStyle: TextStyle(color: VyseColors.textFaint)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SmallButton(label: tr('Default'), onTap: () => setState(() => _urlCtrl.text = active.defaultBaseUrl)),
                    ]),
                  ),
                ],
                _Row(
                  title: tr('Try it'),
                  subtitleWidget: _statusMsg == null
                      ? null
                      : ownText(
                          _statusMsg!,
                          style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: _statusOk ? const Color(0xFF4BE39E) : _danger),
                        ),
                  subtitle: tr('Translates "Hello world" with these settings'),
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      _SmallButton(
                        label: _testing ? tr('Testing…') : tr('Test'),
                        icon: Icons.network_check_rounded,
                        primary: true,
                        onTap: () {
                          if (!_testing) _runTest();
                        },
                      ),
                      if (keyed) _SmallButton(label: tr('Save'), icon: Icons.save_outlined, onTap: _saveProviderConfig),
                    ],
                  ),
                ),
              ],
            ),
            _Section(
              title: tr('Languages and style'),
              subtitle: tr('For novel chapters, a paragraph you hold, manga speech bubbles and synopses.'),
              children: [
                _Row(
                  title: tr('Translate into'),
                  trailing: _PickMenu<String>(
                    value: target,
                    options: [for (final l in kTranslationLanguages) l.code],
                    label: (c) => tr(languageNameForCode(c)),
                    onChanged: AiTranslationSettings.setTargetLanguage,
                  ),
                ),
                _Row(
                  title: tr('Translate from'),
                  subtitle: tr('Auto: worked out for each chapter'),
                  trailing: _PickMenu<String>(
                    value: AiTranslationSettings.sourceLanguage.value,
                    options: ['auto', for (final l in kTranslationLanguages) l.code],
                    label: (c) => c == 'auto' ? tr('Auto') : tr(languageNameForCode(c)),
                    onChanged: AiTranslationSettings.setSourceLanguage,
                  ),
                ),
                _Row(
                  title: tr('Writing style'),
                  subtitle: tr(AiTranslationSettings.stylePreset.value.summary),
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in TranslationStylePreset.values)
                        FilterChipPill(label: tr(s.label), selected: s == AiTranslationSettings.stylePreset.value, onTap: () => AiTranslationSettings.setStylePreset(s)),
                    ],
                  ),
                ),
                _Row(
                  title: tr('Creativity'),
                  subtitle: tr('Lower keeps close to the original; higher reads more freely'),
                  trailing: DpadRail(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _SmallButton(label: '−', onTap: () => AiTranslationSettings.setTemperature(((temperature - .05) * 20).roundToDouble() / 20)),
                      SizedBox(
                        width: 58,
                        child: ownText(temperature.toStringAsFixed(2), textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      ),
                      _SmallButton(label: '+', onTap: () => AiTranslationSettings.setTemperature(((temperature + .05) * 20).roundToDouble() / 20)),
                    ]),
                  ),
                ),
                _Row(
                  title: tr('Your own instructions'),
                  subtitle: tr('Added to every translation, if you like'),
                  below: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      controller: _promptCtrl,
                      maxLines: 3,
                      cursorColor: VyseColors.accent,
                      decoration: InputDecoration(hintText: tr('Keep honorifics (-san, -sama). Use metric units.'), hintStyle: TextStyle(color: VyseColors.textFaint)),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _SmallButton(
                        label: tr('Save'),
                        icon: Icons.check_rounded,
                        onTap: () {
                          AiTranslationSettings.setCustomPrompt(_promptCtrl.text);
                          showToast(context, Text(tr('Instructions saved')), icon: Icons.check_rounded);
                        },
                      ),
                    ),
                  ]),
                ),
              ],
            ),
            _Section(
              title: tr('Reading'),
              children: [
                _Row(
                  title: tr('Translated novels show'),
                  below: _Choice<NovelTranslationViewMode>(
                    value: AiTranslationSettings.novelViewMode.value,
                    options: NovelTranslationViewMode.values,
                    label: (m) => tr(m.label),
                    onChanged: AiTranslationSettings.setNovelViewMode,
                  ),
                ),
                _Row(
                  title: tr('Translate novel chapters as they open'),
                  subtitle: tr('Each new chapter, by itself'),
                  trailing: _Switch(value: AiTranslationSettings.autoTranslateNovels.value, onChanged: AiTranslationSettings.setAutoTranslateNovels),
                ),
                _Row(
                  title: tr('Translated bubbles over the manga page'),
                  subtitle: tr('After a page is translated'),
                  trailing: _Switch(value: AiTranslationSettings.showMangaOverlay.value, onChanged: AiTranslationSettings.setShowMangaOverlay),
                ),
                _Row(
                  title: tr('Clear saved translations'),
                  subtitle: tr('The novel chapters and manga bubbles kept on this device'),
                  trailing: _SmallButton(
                    label: tr('Clear'),
                    onTap: () async {
                      await TranslationCache.clearAll();
                      if (context.mounted) showToast(context, Text(tr('Saved translations cleared')), icon: Icons.cleaning_services_rounded);
                    },
                  ),
                ),
              ],
            ),
            _Section(
              title: tr('Glossary'),
              subtitle: tr('Names, sects and skills always translated the same way, in every chapter.'),
              children: [
                _Row(
                  title: gloss.isEmpty ? tr('No terms yet') : trn(gloss.length, '{n} term', '{n} terms'),
                  subtitle: tr('Holding a paragraph in the reader can pin one too'),
                  trailing: _SmallButton(label: tr('Add'), icon: Icons.add_rounded, onTap: _addGlossaryDialog),
                ),
                for (final g in gloss)
                  _Row(
                    title: '${g.source}  →  ${g.target}',
                    trailing: _SmallButton(label: tr('Remove'), icon: Icons.close_rounded, onTap: () => AiTranslationSettings.removeGlossaryEntry(g.source)),
                  ),
              ],
            ),
            _Section(
              title: tr('AI Quota'),
              subtitle: '${AiQuotaGuard.totalUsedThisMonth} / ${AiQuotaGuard.monthlyBudget == 0 ? '∞' : AiQuotaGuard.monthlyBudget} tokens',
              children: [
                _Row(
                  title: tr('Monthly budget'),
                  trailing: _PickMenu<int>(
                    value: AiQuotaGuard.monthlyBudget,
                    options: const [0, 50000, 200000, 500000, 1000000],
                    label: (v) => v == 0 ? 'Unlimited' : '${v ~/ 1000}k',
                    onChanged: (v) async {
                      await AiQuotaGuard.setMonthlyBudget(v);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                for (final f in AiFeature.values)
                  _Row(
                    title: f.id,
                    trailing: _Switch(
                      value: AiQuotaGuard.isApproved(f),
                      onChanged: (on) async {
                        await AiQuotaGuard.setFeatureApproved(f, on);
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
              ],
            ),
            _Section(
              title: tr('KOReader Sync (kosync)'),
              subtitle: _kosyncStatus ?? 'https://sync.koreader.rocks',
              children: [
                _Row(
                  title: 'Server URL',
                  below: TextField(controller: _kosyncUrlCtrl, decoration: const InputDecoration(hintText: 'https://sync.koreader.rocks')),
                ),
                _Row(
                  title: tr('Username'),
                  below: TextField(controller: _kosyncUserCtrl),
                ),
                _Row(
                  title: tr('Password'),
                  below: TextField(controller: _kosyncPassCtrl, obscureText: true),
                ),
                _Row(
                  title: 'kosync',
                  trailing: _SmallButton(
                    label: tr('Save'),
                    icon: Icons.check_rounded,
                    onTap: _saveKosync,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A chip with a long name (an engine, a model ID) made smaller on a narrow screen rather
/// than running past its edge.
Widget _fitChip(Widget chip) => FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: chip);

/// A choice from a list, as a button that opens it (Settings' own dropdown, for a value that
/// is not one of AppSettings').
class _PickMenu<T> extends StatelessWidget {
  const _PickMenu({required this.value, required this.options, required this.label, required this.onChanged});
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => VyseMenuButton<T>(
    tooltip: '',
    color: VyseColors.surfaceHi,
    initialValue: value,
    onSelected: onChanged,
    itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, height: 38, child: ownText(label(o)))],
    child: Container(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
      decoration: Look.box(color: VyseColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ownText(label(value), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        const SizedBox(width: 6),
        Icon(Icons.expand_more_rounded, size: 18, color: VyseColors.textDim),
      ]),
    ),
  );
}

class _OfflineGgufSection extends StatelessWidget {
  const _OfflineGgufSection({required this.pathCtrl, required this.onStatus});
  final TextEditingController pathCtrl;
  final void Function(bool ok, String msg) onStatus;

  @override
  Widget build(BuildContext context) {
    final mgr = LocalModelManager.instance;
    final runtimeOk = LocalLlamaEngine.isRuntimeAvailable;

    return ListenableBuilder(
      listenable: Listenable.merge([
        mgr.activePath,
        mgr.downloadedPaths,
        mgr.downloadingModelId,
        mgr.downloadProgress,
        mgr.downloadStatus,
      ]),
      builder: (context, _) {
        final activePath = mgr.activePath.value;
        final downloaded = mgr.downloadedPaths.value;
        final busyId = mgr.downloadingModelId.value;
        final progress = mgr.downloadProgress.value;
        final statusText = mgr.downloadStatus.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .14),
                border: Border.all(color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .4)),
              ),
              child: Row(
                children: [
                  Icon(runtimeOk ? Icons.memory_rounded : Icons.warning_amber_rounded,
                      size: 16, color: runtimeOk ? const Color(0xFF3DDC97) : _danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ownText(
                      runtimeOk
                          ? tr('Native llama.cpp engine loaded on-device.')
                          : tr('Native libvysetv_llama runtime not found on this OS build.'),
                      style: TextStyle(fontSize: 12, color: runtimeOk ? const Color(0xFF9BF6CE) : _danger),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final m in kRecommendedGgufModels)
              Builder(builder: (context) {
                final savedPath = downloaded[m.id];
                final isDl = busyId == m.id;
                final isSelected = savedPath != null && activePath == savedPath;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: VyseColors.surfaceHi.withValues(alpha: isSelected ? .95 : .6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ownText('${m.name} · ${m.sizeLabel}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                ownText(m.summary, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isDl)
                            _SmallButton(label: tr('Cancel'), icon: Icons.close_rounded, onTap: mgr.cancelDownload)
                          else if (savedPath != null) ...[
                            if (!isSelected)
                              _SmallButton(
                                label: tr('Use'),
                                onTap: () {
                                  mgr.setActiveModelPath(savedPath);
                                  pathCtrl.text = savedPath;
                                },
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: VyseColors.accent.withValues(alpha: .2),
                                ),
                                child: Text(tr('Active'), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
                              ),
                            const SizedBox(width: 8),
                            _SmallButton(label: tr('Delete'), icon: Icons.delete_outline_rounded, danger: true, onTap: () => mgr.deleteModel(m)),
                          ] else
                            _SmallButton(
                              label: tr('Download'),
                              icon: Icons.download_rounded,
                              onTap: () async {
                                if (busyId != null) return;
                                try {
                                  await mgr.downloadModel(m);
                                  pathCtrl.text = mgr.activePath.value;
                                  onStatus(true, tr('Downloaded & activated {name}', {'name': m.name}));
                                } catch (e) {
                                  onStatus(false, '$e');
                                }
                              },
                            ),
                        ],
                      ),
                      if (isDl) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: progress > 0 ? progress : null, minHeight: 4, borderRadius: BorderRadius.circular(999)),
                        if (statusText != null) ...[
                          const SizedBox(height: 4),
                          ownText(statusText, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                        ],
                      ],
                    ],
                  ),
                );
              }),
            const SizedBox(height: 6),
            TextField(
              controller: pathCtrl,
              decoration: InputDecoration(
                labelText: tr('Custom local .gguf file path'),
                hintText: tr('/storage/emulated/0/Download/qwen2.5.gguf'),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _SmallButton(
                  label: tr('Use Path'),
                  icon: Icons.folder_open_rounded,
                  onTap: () async {
                    await mgr.setActiveModelPath(pathCtrl.text);
                    onStatus(true, tr('Custom GGUF path updated'));
                  },
                ),
                _SmallButton(
                  label: tr('Unload RAM'),
                  icon: Icons.eject_rounded,
                  onTap: () async {
                    await LocalLlamaEngine.instance.unload();
                    onStatus(true, tr('Unloaded offline model from RAM'));
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
