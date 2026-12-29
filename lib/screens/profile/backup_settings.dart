import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/account/account_sync.dart' show SyncSource;
import '../../data/account/settings_backup.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail, DpadStart;
import '../../widgets/common.dart';
import '../../widgets/m3.dart';
import '../../widgets/section_chrome.dart' show FilterChipPill;
import '../../widgets/tv.dart' show TvButton;
import '../../widgets/liquid.dart';
import '../../core/look.dart';
import '../../core/liquid.dart';

/// Full-featured Backup & Restore panel inside Settings / Profile.
class BackupSettingsView extends StatefulWidget {
  const BackupSettingsView({
    super.key,
    this.service,
    this.lanNode,
    this.sources,
  });

  final VyseBackupService? service;
  final LanBubbleNode? lanNode;
  final List<SyncSource>? sources;

  @override
  State<BackupSettingsView> createState() => _BackupSettingsViewState();
}

class _BackupSettingsViewState extends State<BackupSettingsView> {
  VyseBackupService get _svc => widget.service ?? VyseBackupService.instance;
  LanBubbleNode get _node => widget.lanNode ?? LanBubbleSync.instance;

  Set<String> _exportScopes = Set<String>.from(VyseBackupScopes.fullNoCredentialsPreset);
  List<VyseBackupFileInfo> _files = const [];
  String _folderPath = '';
  bool _loadingFiles = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _svc.revision.addListener(_refreshFiles);
    unawaited(_refreshFiles());
  }

  @override
  void dispose() {
    _svc.revision.removeListener(_refreshFiles);
    super.dispose();
  }

  Future<void> _refreshFiles() async {
    try {
      final dir = await _svc.backupDirectory();
      final list = await _svc.listLocalBackups();
      if (!mounted) return;
      setState(() {
        _folderPath = dir.path;
        _files = list;
        _loadingFiles = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingFiles = false);
    }
  }

  void _toast(String msg, {IconData icon = Icons.check_circle_outline_rounded}) {
    if (!mounted) return;
    showToast(context, ownText(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
  }

  void _applyPreset(Set<String> preset) {
    setState(() => _exportScopes = Set<String>.from(preset));
  }

  Future<VyseBackupDocument> _buildExportDoc() {
    if (_exportScopes.isEmpty) {
      throw const FormatException('Select at least one category to back up.');
    }
    return _svc.exportDocument(
      scopes: _exportScopes,
      sources: widget.sources,
      lanNode: _node,
    );
  }

  Future<void> _saveBackupFile({bool askCustomPath = false}) async {
    if (_busy) return;
    if (_exportScopes.isEmpty) {
      _toast(tr('Select at least one scope below first.'), icon: Icons.info_outline_rounded);
      return;
    }

    String? customPath;
    if (askCustomPath) {
      final stamp = _formatStamp(DateTime.now());
      final sep = Platform.pathSeparator;
      final suggested = _folderPath.isNotEmpty ? '$_folderPath${sep}vysetv-backup-$stamp.json' : 'vysetv-backup-$stamp.json';
      customPath = await _promptPathDialog(
        title: tr('Save Backup As'),
        subtitle: tr('Enter the full destination path for your .json backup file.'),
        initialValue: suggested,
        confirmLabel: tr('Save'),
      );
      if (customPath == null || customPath.trim().isEmpty) return;
    }

    setState(() => _busy = true);
    try {
      final doc = await _buildExportDoc();
      final saved = await _svc.saveToFile(doc, customPath: customPath);
      await _refreshFiles();
      final p = doc.preview();
      _toast(trn(p.totalItems, 'Saved {n} items to {path}', 'Saved {n} items to {path}', {'path': saved.path}));
    } catch (e) {
      _toast(tr('Backup failed: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyBackupJson() async {
    if (_busy) return;
    if (_exportScopes.isEmpty) {
      _toast(tr('Select at least one scope below first.'), icon: Icons.info_outline_rounded);
      return;
    }
    setState(() => _busy = true);
    try {
      final doc = await _buildExportDoc();
      final jsonText = doc.encode(pretty: true);
      await Clipboard.setData(ClipboardData(text: jsonText));
      final kb = (jsonText.length / 1024).toStringAsFixed(1);
      _toast(trn(doc.preview().totalItems, 'Copied {n} items ({kb} KB JSON) to clipboard', 'Copied {n} items ({kb} KB JSON) to clipboard', {'kb': kb}));
    } catch (e) {
      _toast(tr('Copy failed: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteJsonImport() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = clip?.text?.trim() ?? '';
      if (raw.isEmpty) {
        final manual = await _promptPathDialog(
          title: tr('Paste Backup JSON'),
          subtitle: tr('Clipboard is empty. Paste VyseTV backup JSON below:'),
          initialValue: '',
          confirmLabel: tr('Inspect'),
          multiline: true,
        );
        if (manual == null || manual.trim().isEmpty) return;
        final doc = VyseBackupDocument.parseJsonOrThrow(manual);
        await _openImportPreview(doc, sourceLabel: tr('Pasted JSON'));
        return;
      }
      final doc = VyseBackupDocument.parseJsonOrThrow(raw);
      await _openImportPreview(doc, sourceLabel: tr('Clipboard JSON'));
    } catch (e) {
      _toast('$e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _importFromFilePath() async {
    final sep = Platform.pathSeparator;
    final initial = _folderPath.isNotEmpty ? '$_folderPath$sep' : '';
    final path = await _promptPathDialog(
      title: tr('Import Backup File'),
      subtitle: tr('Enter the full path to a VyseTV .json backup file:'),
      initialValue: initial,
      confirmLabel: tr('Open'),
    );
    if (path == null || path.trim().isEmpty) return;
    try {
      final doc = await _svc.readBackupFile(File(path.trim()));
      await _openImportPreview(doc, sourceLabel: path.trim());
    } catch (e) {
      _toast(tr('Could not open file: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _openWebBridge() async {
    if (_exportScopes.isEmpty) {
      _toast(tr('Select at least one category first.'), icon: Icons.info_outline_rounded);
      return;
    }
    late final VyseBackupDocument snapshotDoc;
    try {
      snapshotDoc = await _buildExportDoc();
    } catch (e) {
      _toast('$e', icon: Icons.error_outline_rounded);
      return;
    }

    VyseBackupDocument? uploadedDoc;
    final bridge = BackupWebBridge(
      buildDocument: () => snapshotDoc,
      onUploaded: (doc) async {
        uploadedDoc = doc;
        if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      },
    );

    try {
      final session = await bridge.start();
      if (!mounted) {
        await bridge.stop();
        return;
      }
      await showVyseDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierColor: Colors.black.withValues(alpha: .65),
        builder: (ctx) => _WebBridgeDialog(session: session, preview: snapshotDoc.preview()),
      );
    } catch (e) {
      _toast(tr('Could not start browser transfer: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    } finally {
      await bridge.stop();
    }

    if (uploadedDoc != null && mounted) {
      await _openImportPreview(uploadedDoc!, sourceLabel: tr('Browser Upload'));
    }
  }

  Future<void> _restoreSavedFile(VyseBackupFileInfo info) async {
    try {
      final doc = await _svc.readBackupFile(info.file);
      await _openImportPreview(doc, sourceLabel: info.fileName);
    } catch (e) {
      _toast(tr('Could not read {fileName}: {e}', {'fileName': info.fileName, 'e': e}), icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _copySavedFile(VyseBackupFileInfo info) async {
    try {
      final text = await info.file.readAsString();
      await Clipboard.setData(ClipboardData(text: text));
      _toast(tr('Copied {fileName} to clipboard', {'fileName': info.fileName}));
    } catch (e) {
      _toast(tr('Copy failed: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _deleteSavedFile(VyseBackupFileInfo info) async {
    final yes =
        await showVyseDialog<bool>(
          context: context,
          builder: (ctx) => VyseAlertDialog(
            backgroundColor: VyseColors.surfaceHi,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            title: Text(tr('Delete Backup?'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            content: Text(tr('Delete {fileName} from this device?', {'fileName': info.fileName}), style: TextStyle(color: VyseColors.textDim)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Delete'), style: const TextStyle(color: Color(0xFFF26B6B), fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ) ??
        false;
    if (!yes) return;
    await _svc.deleteBackupFile(info.file);
    await _refreshFiles();
    _toast(tr('Deleted {fileName}', {'fileName': info.fileName}), icon: Icons.delete_outline_rounded);
  }

  Future<void> _openImportPreview(VyseBackupDocument doc, {required String sourceLabel}) async {
    final preview = doc.preview();
    if (preview.availableScopes.isEmpty) {
      _toast(tr('This backup contains no restorable sections.'), icon: Icons.info_outline_rounded);
      return;
    }
    final decision = await showVyseDialog<_ImportDecision>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black.withValues(alpha: .65),
      builder: (_) => _ImportPreviewDialog(doc: doc, preview: preview, sourceLabel: sourceLabel),
    );
    if (decision == null || decision.scopes.isEmpty) return;

    setState(() => _busy = true);
    try {
      final res = await _svc.applyDocument(
        doc,
        scopes: decision.scopes,
        replaceExisting: decision.replaceExisting,
        createSafetySnapshot: decision.createSafetySnapshot,
        sources: widget.sources,
        lanNode: _node,
      );
      await _refreshFiles();
      _toast([
        tr('Restored {items} across {sections}', {
          'items': trn(res.appliedItems, '{n} items', '{n} items'),
          'sections': trn(res.appliedScopes.length, '{n} sections', '{n} sections'),
        }),
        if (res.removedItems > 0) trn(res.removedItems, '{n} removed', '{n} removed'),
        if (res.warnings.isNotEmpty) trn(res.warnings.length, '{n} note', '{n} notes'),
      ].join(tr(', ')));
    } catch (e) {
      _toast(tr('Restore failed: {e}', {'e': e}), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _promptPathDialog({
    required String title,
    required String subtitle,
    required String initialValue,
    required String confirmLabel,
    bool multiline = false,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    try {
      return await showVyseDialog<String>(
        context: context,
        builder: (ctx) => VyseAlertDialog(
          backgroundColor: VyseColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: ownText(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ownText(subtitle, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  maxLines: multiline ? 6 : 2,
                  minLines: multiline ? 4 : 1,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: VyseColors.ink.withValues(alpha: .05),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: ownText(confirmLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final presetSettingsSelected =
        _exportScopes.length == VyseBackupScopes.settingsOnlyPreset.length &&
        _exportScopes.containsAll(VyseBackupScopes.settingsOnlyPreset);
    final presetFullSelected =
        _exportScopes.length == VyseBackupScopes.fullNoCredentialsPreset.length &&
        _exportScopes.containsAll(VyseBackupScopes.fullNoCredentialsPreset);
    final presetAllKeysSelected =
        _exportScopes.length == VyseBackupScopes.completeWithCredentialsPreset.length &&
        _exportScopes.containsAll(VyseBackupScopes.completeWithCredentialsPreset);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BackupSection(
          title: tr('Export Backup'),
          subtitle: tr('Your setup, lists and preferences in one .json file, to keep or to move to another device.'),
          children: [
            _BackupRow(
              title: tr('What goes in'),
              subtitle: tr('{n} of {n2} parts, picked one by one at the foot of this page', {'n': _exportScopes.length, 'n2': VyseBackupScopes.all.length}),
              below: DpadRail(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChipPill(
                      label: tr('Settings'),
                      icon: Icons.tune_rounded,
                      selected: presetSettingsSelected,
                      onTap: () => _applyPreset(VyseBackupScopes.settingsOnlyPreset),
                    ),
                    FilterChipPill(
                      label: tr('Full (No Keys)'),
                      icon: Icons.layers_outlined,
                      selected: presetFullSelected,
                      onTap: () => _applyPreset(VyseBackupScopes.fullNoCredentialsPreset),
                    ),
                    FilterChipPill(
                      label: tr('All + Keys'),
                      icon: Icons.vpn_key_outlined,
                      selected: presetAllKeysSelected,
                      onTap: () => _applyPreset(VyseBackupScopes.completeWithCredentialsPreset),
                    ),
                  ],
                ),
              ),
            ),
            _BackupRow(
              title: tr('Save or send it'),
              subtitle: _folderPath.isEmpty ? tr('To a file here, the clipboard, or another device through its browser.') : tr('Saved in {folderPath}', {'folderPath': _folderPath}),
              below: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BackupButton(
                    label: tr('Save Backup'),
                    icon: Icons.save_alt_rounded,
                    primary: true,
                    onTap: _busy ? null : () => unawaited(_saveBackupFile()),
                  ),
                  _BackupButton(
                    label: tr('Save As...'),
                    icon: Icons.drive_file_rename_outline_rounded,
                    onTap: _busy ? null : () => unawaited(_saveBackupFile(askCustomPath: true)),
                  ),
                  _BackupButton(
                    label: tr('Copy JSON'),
                    icon: Icons.copy_all_rounded,
                    onTap: _busy ? null : () => unawaited(_copyBackupJson()),
                  ),
                  _BackupButton(
                    label: tr('Browser QR'),
                    icon: Icons.qr_code_2_rounded,
                    onTap: _busy ? null : () => unawaited(_openWebBridge()),
                  ),
                ],
              ),
            ),
          ],
        ),
        _BackupSection(
          title: tr('Import & Restore'),
          subtitle: tr('You see what a backup holds before anything changes, and a safety backup of this device is saved first.'),
          children: [
            _BackupRow(
              title: tr('Restore from somewhere else'),
              subtitle: tr('A .json file, JSON on the clipboard, or a file sent from a phone or computer\'s browser.'),
              below: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BackupButton(
                    label: tr('Paste JSON'),
                    icon: Icons.content_paste_go_rounded,
                    onTap: _busy ? null : () => unawaited(_pasteJsonImport()),
                  ),
                  _BackupButton(
                    label: tr('Open File'),
                    icon: Icons.folder_open_rounded,
                    onTap: _busy ? null : () => unawaited(_importFromFilePath()),
                  ),
                  _BackupButton(
                    label: tr('Receive QR'),
                    icon: Icons.upload_file_rounded,
                    onTap: _busy ? null : () => unawaited(_openWebBridge()),
                  ),
                ],
              ),
            ),
            if (_loadingFiles)
              _BackupRow(title: tr('Looking for backups…'), subtitle: tr('In the VyseTV Backups and Downloads folders.'))
            else if (_files.isEmpty)
              _BackupRow(
                title: tr('No backups on this device yet'),
                subtitle: tr('Press Save Backup above, or put a VyseTV .json backup in {folderPath}.', {'folderPath': _folderPath}),
                trailing: _BackupButton(
                  label: tr('Refresh'),
                  icon: Icons.refresh_rounded,
                  onTap: () => unawaited(_refreshFiles()),
                ),
              )
            else ...[
              _BackupRow(
                title: tr('Backups on this device ({n})', {'n': _files.length}),
                subtitle: tr('Restore shows what one holds, then merges it or replaces what is here.'),
                trailing: _BackupButton(
                  label: tr('Refresh'),
                  icon: Icons.refresh_rounded,
                  onTap: () => unawaited(_refreshFiles()),
                ),
              ),
              for (final f in _files)
                _BackupRow(
                  title: f.fileName,
                  subtitle:
                      [
                        _formatReadableDate(f.preview.exportedAt),
                        f.preview.deviceName,
                        trn(f.preview.totalItems, '{n} items', '{n} items'),
                        tr('{n} KB', {'n': (f.sizeBytes / 1024).toStringAsFixed(1)}),
                        if (f.isSafetySnapshot) tr('Pre-import safety snapshot'),
                        if (f.preview.containsCredentials) tr('Includes API keys'),
                      ].join(' · '),
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _BackupButton(
                        label: tr('Restore...'),
                        icon: Icons.restore_rounded,
                        primary: true,
                        onTap: _busy ? null : () => unawaited(_restoreSavedFile(f)),
                      ),
                      _BackupButton(
                        label: tr('Copy JSON'),
                        icon: Icons.copy_rounded,
                        onTap: _busy ? null : () => unawaited(_copySavedFile(f)),
                      ),
                      _BackupButton(
                        label: tr('Delete'),
                        icon: Icons.delete_outline_rounded,
                        onTap: _busy ? null : () => unawaited(_deleteSavedFile(f)),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
        _BackupSection(
          title: tr('The parts of a backup'),
          subtitle: tr('Which lists, settings and keys go into the backups you save or send.'),
          children: [
            for (final scope in VyseBackupScopes.all)
              _BackupRow(
                title: scope.isCredential ? tr('{title} (Sensitive)', {'title': scope.title}) : scope.title,
                subtitle: scope.subtitle,
                trailing: _BackupSwitch(
                  value: _exportScopes.contains(scope.id),
                  onChanged: (on) => setState(() {
                    if (on) {
                      _exportScopes.add(scope.id);
                    } else {
                      _exportScopes.remove(scope.id);
                    }
                  }),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ImportDecision {
  const _ImportDecision({
    required this.scopes,
    required this.replaceExisting,
    required this.createSafetySnapshot,
  });

  final Set<String> scopes;
  final bool replaceExisting;
  final bool createSafetySnapshot;
}

class _ImportPreviewDialog extends StatefulWidget {
  const _ImportPreviewDialog({
    required this.doc,
    required this.preview,
    required this.sourceLabel,
  });

  final VyseBackupDocument doc;
  final VyseBackupPreview preview;
  final String sourceLabel;

  @override
  State<_ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<_ImportPreviewDialog> {
  late final Set<String> _selected = Set<String>.from(widget.preview.availableScopes);
  bool _replaceExisting = false;
  bool _createSafetySnapshot = true;

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    return VyseDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Review Backup Before Restoring'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                tr('From {deviceName} ({platform}) · Profile: {profileName} · {formatReadableDate}', {'deviceName': p.deviceName, 'platform': p.platform, 'profileName': p.profileName, 'formatReadableDate': _formatReadableDate(p.exportedAt)}),
                style: TextStyle(fontSize: 13, color: VyseColors.textDim),
              ),
              Text(
                tr('Source: {sourceLabel}', {'sourceLabel': widget.sourceLabel}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: VyseColors.textSoft),
              ),
              if (p.containsCredentials) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: VyseColors.accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    tr('This backup includes API keys / Usenet credentials. Uncheck "API Keys & Usenet Credentials" below if you want to skip restoring keys.'),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final scopeId in VyseBackupScopes.all.map((e) => e.id).where(p.availableScopes.contains))
                        _CheckRow(
                          title: VyseBackupScopes.titleFor(scopeId),
                          subtitle: trn(p.scopeCounts[scopeId] ?? 0, '{n} item', '{n} items'),
                          value: _selected.contains(scopeId),
                          onChanged: (v) => setState(() {
                            if (v) {
                              _selected.add(scopeId);
                            } else {
                              _selected.remove(scopeId);
                            }
                          }),
                        ),
                      Divider(height: 18, color: VyseColors.stroke),
                      _CheckRow(
                        title: tr('Replace what is here'),
                        subtitle: tr('Off: merged with what this device has. On: what this backup lacks is removed from the lists picked above.'),
                        value: _replaceExisting,
                        onChanged: (v) => setState(() => _replaceExisting = v),
                      ),
                      _CheckRow(
                        title: tr('Save a safety backup first'),
                        subtitle: tr('A dated snapshot of this device, to go back to.'),
                        value: _createSafetySnapshot,
                        onChanged: (v) => setState(() => _createSafetySnapshot = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  PillButton(
                    label: tr('Cancel'),
                    icon: Icons.close_rounded,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  DpadStart(
                    child: PillButton(
                      label: tr('Restore ({n})', {'n': _selected.length}),
                      icon: Icons.restore_rounded,
                      primary: true,
                      onTap: _selected.isEmpty
                          ? () {}
                          : () => Navigator.of(context).pop(
                                _ImportDecision(
                                  scopes: Set<String>.from(_selected),
                                  replaceExisting: _replaceExisting,
                                  createSafetySnapshot: _createSafetySnapshot,
                                ),
                              ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WebBridgeDialog extends StatelessWidget {
  const _WebBridgeDialog({required this.session, required this.preview});

  final BackupWebBridgeSession session;
  final VyseBackupPreview preview;

  @override
  Widget build(BuildContext context) => VyseDialog(
    backgroundColor: VyseColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 660),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: LayoutBuilder(
          builder: (_, box) {
            final wide = box.maxWidth >= 460;
            final qr = Container(
              width: 180,
              height: 180,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(
                data: session.url,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
              ),
            );
            final info = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Browser Backup & Restore'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                  trn(preview.totalItems, 'Scan this QR code or open the address in any browser on the same Wi-Fi/LAN to download this backup ({n} items) or upload a .json backup file to this device.', 'Scan this QR code or open the address in any browser on the same Wi-Fi/LAN to download this backup ({n} items) or upload a .json backup file to this device.'),
                  style: TextStyle(fontSize: 13.5, color: VyseColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  session.url,
                  style: TextStyle(fontSize: 12.5, color: VyseColors.textSoft, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    PillButton(
                      label: tr('Copy URL'),
                      icon: Icons.copy_rounded,
                      onTap: () => unawaited(Clipboard.setData(ClipboardData(text: session.url))),
                    ),
                    DpadStart(
                      child: PillButton(
                        label: tr('Close'),
                        icon: Icons.close_rounded,
                        primary: true,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ],
                ),
              ],
            );
            if (wide) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [qr, const SizedBox(width: 24), Expanded(child: info)],
              );
            }
            return Column(mainAxisSize: MainAxisSize.min, children: [qr, const SizedBox(height: 18), info]);
          },
        ),
      ),
    ),
  );
}

class _BackupSection extends StatelessWidget {
  const _BackupSection({required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 34),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ownText(
          title,
          style: tvLook
              ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)
              : TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: tracking(-.4)),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          ownText(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim)),
        ],
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: VyseColors.surface,
            borderRadius: BorderRadius.circular(18),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: VyseColors.stroke),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _BackupRow extends StatelessWidget {
  const _BackupRow({required this.title, this.subtitle, this.trailing, this.below});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ownText(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    ownText(subtitle!, style: TextStyle(fontSize: 13, color: VyseColors.textDim, height: 1.35)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 14), trailing!],
          ],
        ),
        if (below != null) ...[const SizedBox(height: 12), below!],
      ],
    ),
  );
}

/// A button of these settings, drawn as Settings draws its own (a small pill, the main one
/// filled; TV M3's or Material 3's button in those looks). While something is under way
/// ([onTap] null) a press does nothing.
class _BackupButton extends StatelessWidget {
  const _BackupButton({required this.label, required this.icon, required this.onTap, this.primary = false});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final tap = onTap ?? () {};
    if (!classicLook) {
      if (tvLook) return primary ? TvButton(icon: icon, label: label, onTap: tap) : TvButton.outlined(icon: icon, label: label, onTap: tap);
      return M3Button(icon: icon, label: label, onTap: tap, kind: primary ? M3Kind.filled : M3Kind.tonal);
    }
    final idle = onTap == null;
    return Pressable(
      onTap: tap,
      builder: (context, hovered, pressed) {
        final fg = primary ? VyseColors.onPill : (idle ? VyseColors.textDim : VyseColors.text);
        return Squish(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 18, 11),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(14),
              color: primary ? VyseColors.pill(hovered, rest: const Color(0xFFF1F1F5), lit: Colors.white) : VyseColors.ink.withValues(alpha: hovered ? .14 : .07),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 7),
              ownText(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
            ]),
          ),
        );
      },
    );
  }
}

/// A part of a backup to restore, or a way to restore it: the whole row is pressed, a tick
/// box shows whether it is on.
class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Pressable(
      onTap: () => onChanged(!value),
      focusRadius: 10,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: Look.box(borderRadius: BorderRadius.circular(14), color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0)),
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: value ? VyseColors.accent : Colors.transparent,
            ),
            child: value ? Icon(Icons.check_rounded, size: 16, color: VyseColors.onAccent) : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ownText(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              ownText(subtitle, style: TextStyle(fontSize: 12, color: VyseColors.textDim, height: 1.3)),
            ]),
          ),
        ]),
      ),
    ),
  );
}

class _BackupSwitch extends StatelessWidget {
  const _BackupSwitch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Liquid.on
      ? Pressable(onTap: () => onChanged(!value), focusRadius: 14, builder: (context, _, _) => LiquidSwitch(value: value, onChanged: onChanged))
      : classicLook
      ? Pressable(
          onTap: () => onChanged(!value),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 48,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: Look.box(
              borderRadius: BorderRadius.circular(18),
              color: value ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .22 : .14),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
              child: Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              ),
            ),
          ),
        )
      : M3Switch(value: value, onChanged: onChanged);
}

String _formatStamp(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}${two(dt.month)}${two(dt.day)}-${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
}

String _formatReadableDate(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}
