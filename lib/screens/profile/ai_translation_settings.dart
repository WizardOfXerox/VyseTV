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

  bool _showKey = false;
  bool _testing = false;
  String? _statusMsg;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    _syncControllers();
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
      _statusMsg = '${p.label} settings saved.';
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
        _statusMsg = 'Connected (${p.label}): "Hello world" → "$out"';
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
    final added = await showDialog<GlossaryEntry>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: const Text('Add Glossary Rule'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: srcCtrl,
              decoration: const InputDecoration(labelText: 'Source Term / Name', hintText: 'e.g. 鬼滅の刃 or Sung Jin-Woo'),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: dstCtrl,
              decoration: const InputDecoration(labelText: 'Fixed Translation', hintText: 'e.g. Demon Slayer'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final s = srcCtrl.text.trim();
              final d = dstCtrl.text.trim();
              if (s.isEmpty || d.isEmpty) return;
              Navigator.of(ctx).pop(GlossaryEntry(source: s, target: d));
            },
            child: const Text('Add'),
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

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Section(
              title: 'Provider & Credentials',
              subtitle: 'Google Translate works free with no key. Add a Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, NVIDIA, or Ollama endpoint for high-context novels and Manga Vision.',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in TranslationProvider.values)
                        FilterChipPill(
                          label: p.supportsVision ? '${p.label} · Vision' : p.label,
                          selected: p == active,
                          onTap: () => _selectProvider(p),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(active.subtitle, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                      const SizedBox(height: 12),
                      if (active == TranslationProvider.localGguf) ...[
                        _OfflineGgufSection(
                          pathCtrl: _ggufPathCtrl,
                          onStatus: (ok, msg) => setState(() {
                            _statusOk = ok;
                            _statusMsg = msg;
                          }),
                        ),
                        const SizedBox(height: 14),
                      ] else if (active != TranslationProvider.google) ...[
                        TextField(
                          controller: _keyCtrl,
                          obscureText: !_showKey,
                          decoration: InputDecoration(
                            labelText: active.requiresKey ? '${active.label} API Key' : 'API Key (optional)',
                            hintText: 'Paste key (stored in device keychain)',
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _showKey = !_showKey),
                              icon: Icon(_showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _modelCtrl,
                          decoration: InputDecoration(
                            labelText: 'Model ID',
                            hintText: active.defaultModel,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final m in active.suggestedModels)
                              ActionChip(
                                label: Text(m, style: const TextStyle(fontSize: 11.5)),
                                onPressed: () => setState(() => _modelCtrl.text = m),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _urlCtrl,
                          decoration: InputDecoration(
                            labelText: 'Endpoint Base URL',
                            hintText: active.defaultBaseUrl,
                            suffixIcon: TextButton(
                              onPressed: () => setState(() => _urlCtrl.text = active.defaultBaseUrl),
                              child: const Text('Default'),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          if (active != TranslationProvider.google && active != TranslationProvider.localGguf)
                            FilledButton.tonalIcon(
                              onPressed: _saveProviderConfig,
                              icon: const Icon(Icons.save_outlined, size: 18),
                              label: const Text('Save Credentials'),
                            ),
                          FilledButton.icon(
                            onPressed: _testing ? null : _runTest,
                            icon: _testing
                                ? const SizedBox.square(
                                    dimension: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.bolt_rounded, size: 18),
                            label: Text(_testing ? 'Testing…' : 'Test Connection'),
                          ),
                        ],
                      ),
                      if (_statusMsg != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _statusMsg!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: _statusOk ? const Color(0xFF4BE39E) : _danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Languages & Prose Style',
              subtitle: 'Applies to Light Novel chapters, selected phrases, Manga speech bubbles, and synopses.',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Target Language', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                            SizedBox(height: 2),
                            Text('Language all AI translations convert into', style: TextStyle(fontSize: 12, color: Colors.white60)),
                          ],
                        ),
                      ),
                      DropdownButton<String>(
                        value: kTranslationLanguages.any((l) => l.code == AiTranslationSettings.targetLanguage.value)
                            ? AiTranslationSettings.targetLanguage.value
                            : 'en',
                        dropdownColor: VyseColors.surfaceHi,
                        items: [
                          for (final l in kTranslationLanguages)
                            DropdownMenuItem(value: l.code, child: Text(l.name)),
                        ],
                        onChanged: (v) {
                          if (v != null) AiTranslationSettings.setTargetLanguage(v);
                        },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Source Language', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                            SizedBox(height: 2),
                            Text('Leave Auto to detect per chapter automatically', style: TextStyle(fontSize: 12, color: Colors.white60)),
                          ],
                        ),
                      ),
                      DropdownButton<String>(
                        value: AiTranslationSettings.sourceLanguage.value,
                        dropdownColor: VyseColors.surfaceHi,
                        items: [
                          const DropdownMenuItem(value: 'auto', child: Text('Auto Detect')),
                          for (final l in kTranslationLanguages)
                            DropdownMenuItem(value: l.code, child: Text(l.name)),
                        ],
                        onChanged: (v) {
                          if (v != null) AiTranslationSettings.setSourceLanguage(v);
                        },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Writing Style Preset', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text(AiTranslationSettings.stylePreset.value.summary, style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in TranslationStylePreset.values)
                            FilterChipPill(
                              label: s.label,
                              selected: s == AiTranslationSettings.stylePreset.value,
                              onTap: () => AiTranslationSettings.setStylePreset(s),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('Creativity (Temperature)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Text(AiTranslationSettings.temperature.value.toStringAsFixed(2), style: TextStyle(color: VyseColors.textDim)),
                        ],
                      ),
                      Slider(
                        min: 0,
                        max: 1,
                        divisions: 20,
                        value: AiTranslationSettings.temperature.value.clamp(0.0, 1.0),
                        onChanged: (v) => AiTranslationSettings.setTemperature(v),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _promptCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Custom Translation Instructions (optional)',
                          hintText: 'e.g. Keep honorifics (-san, -sama). Use metric units.',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () {
                            AiTranslationSettings.setCustomPrompt(_promptCtrl.text);
                            showToast(context, const Text('Custom prompt saved'), icon: Icons.check_rounded);
                          },
                          icon: const Icon(Icons.check_rounded, size: 17),
                          label: const Text('Save Instructions'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Reader Behavior & Cache',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Default Novel View Mode', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final m in NovelTranslationViewMode.values)
                            FilterChipPill(
                              label: m.label,
                              selected: m == AiTranslationSettings.novelViewMode.value,
                              onTap: () => AiTranslationSettings.setNovelViewMode(m),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-translate novel chapters on open', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: Text('Automatically runs translation when opening a new chapter.', style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                  value: AiTranslationSettings.autoTranslateNovels.value,
                  onChanged: AiTranslationSettings.setAutoTranslateNovels,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show manga bubble overlay after translate', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: Text('Overlay translated speech bubbles directly on comic pages.', style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                  value: AiTranslationSettings.showMangaOverlay.value,
                  onChanged: AiTranslationSettings.setShowMangaOverlay,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Clear cached translations', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: Text('Frees stored translated novel chapters and manga bubble layouts.', style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                  trailing: OutlinedButton(
                    onPressed: () async {
                      await TranslationCache.clearAll();
                      if (context.mounted) {
                        showToast(context, const Text('Translation cache cleared'), icon: Icons.cleaning_services_rounded);
                      }
                    },
                    child: const Text('Clear'),
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Glossary (${gloss.length})',
              subtitle: 'Pin names, sect titles, or skills so AI models translate them identically in every chapter.',
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _addGlossaryDialog,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add Glossary Term'),
                      ),
                      if (gloss.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        for (final g in gloss)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${g.source}  →  ${g.target}', style: const TextStyle(fontSize: 13.5)),
                            trailing: IconButton(
                              tooltip: 'Remove',
                              onPressed: () => AiTranslationSettings.removeGlossaryEntry(g.source),
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                          ),
                      ],
                    ],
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
                borderRadius: BorderRadius.circular(10),
                color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .14),
                border: Border.all(color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .4)),
              ),
              child: Row(
                children: [
                  Icon(runtimeOk ? Icons.memory_rounded : Icons.warning_amber_rounded,
                      size: 16, color: runtimeOk ? const Color(0xFF3DDC97) : _danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      runtimeOk
                          ? 'Native llama.cpp engine loaded on-device.'
                          : 'Native libvysetv_llama runtime not found on this OS build.',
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
                    borderRadius: BorderRadius.circular(12),
                    color: VyseColors.surfaceHi.withValues(alpha: isSelected ? .95 : .6),
                    border: Border.all(color: isSelected ? VyseColors.accent : VyseColors.stroke),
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
                                Text('${m.name} · ${m.sizeLabel}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(m.summary, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isDl)
                            TextButton.icon(
                              onPressed: mgr.cancelDownload,
                              icon: const Icon(Icons.close_rounded, size: 17),
                              label: const Text('Cancel'),
                            )
                          else if (savedPath != null) ...[
                            if (!isSelected)
                              FilledButton.tonal(
                                onPressed: () {
                                  mgr.setActiveModelPath(savedPath);
                                  pathCtrl.text = savedPath;
                                },
                                child: const Text('Use'),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: VyseColors.accent.withValues(alpha: .2),
                                ),
                                child: Text('Active', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
                              ),
                            IconButton(
                              tooltip: 'Delete GGUF file',
                              onPressed: () => mgr.deleteModel(m),
                              icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            ),
                          ] else
                            FilledButton.tonalIcon(
                              onPressed: busyId != null
                                  ? null
                                  : () async {
                                      try {
                                        await mgr.downloadModel(m);
                                        pathCtrl.text = mgr.activePath.value;
                                        onStatus(true, 'Downloaded & activated ${m.name}');
                                      } catch (e) {
                                        onStatus(false, '$e');
                                      }
                                    },
                              icon: const Icon(Icons.download_rounded, size: 17),
                              label: const Text('Download'),
                            ),
                        ],
                      ),
                      if (isDl) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: progress > 0 ? progress : null, minHeight: 4, borderRadius: BorderRadius.circular(999)),
                        if (statusText != null) ...[
                          const SizedBox(height: 4),
                          Text(statusText, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                        ],
                      ],
                    ],
                  ),
                );
              }),
            const SizedBox(height: 6),
            TextField(
              controller: pathCtrl,
              decoration: const InputDecoration(
                labelText: 'Custom local .gguf file path',
                hintText: '/storage/emulated/0/Download/qwen2.5.gguf',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await mgr.setActiveModelPath(pathCtrl.text);
                    onStatus(true, 'Custom GGUF path updated');
                  },
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text('Use Path'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await LocalLlamaEngine.instance.unload();
                    onStatus(true, 'Unloaded offline model from RAM');
                  },
                  icon: const Icon(Icons.eject_rounded, size: 17),
                  label: const Text('Unload RAM'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
