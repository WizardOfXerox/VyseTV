// Reusable modal bottom sheet for editing & locking individual metadata fields
// (modeled after Caye's `Versions -> Use this version` override lock).

import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/catalog/metadata_overrides.dart';
import '../../widgets/common.dart';

Future<void> showMetadataLockSheet(
  BuildContext context, {
  required String mediaKey,
  required MetadataSnapshot current,
  VoidCallback? onChanged,
}) async {
  await MetadataOverrideStore.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: VyseColors.surfaceHi,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _MetadataLockSheet(mediaKey: mediaKey, current: current, onChanged: onChanged),
  );
}

class _MetadataLockSheet extends StatefulWidget {
  const _MetadataLockSheet({required this.mediaKey, required this.current, this.onChanged});
  final String mediaKey;
  final MetadataSnapshot current;
  final VoidCallback? onChanged;

  @override
  State<_MetadataLockSheet> createState() => _MetadataLockSheetState();
}

class _MetadataLockSheetState extends State<_MetadataLockSheet> {
  late int _expectedRev = MetadataOverrideStore.revisionOf(widget.mediaKey);
  late final _titleCtrl = TextEditingController(text: _initial(MetadataField.title, widget.current.title));
  late final _synCtrl = TextEditingController(text: _initial(MetadataField.synopsis, widget.current.synopsis));
  late final _posterCtrl = TextEditingController(text: _initial(MetadataField.posterUrl, widget.current.posterUrl));
  late final _yearCtrl = TextEditingController(text: _initial(MetadataField.year, widget.current.year?.toString()));
  String? _conflict;

  String _initial(MetadataField f, String? fallback) {
    final locked = MetadataOverrideStore.forItem(widget.mediaKey)?[f];
    return locked?.value?.toString() ?? fallback ?? '';
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _synCtrl.dispose();
    _posterCtrl.dispose();
    _yearCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveField(MetadataField f, Object? value) async {
    final ok = await MetadataOverrideStore.lockField(
      widget.mediaKey,
      f,
      value,
      source: 'manual',
      expectedRevision: _expectedRev,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() => _conflict = 'Updated elsewhere — reopen to apply cleanly.');
      return;
    }
    setState(() {
      _expectedRev = MetadataOverrideStore.revisionOf(widget.mediaKey);
      _conflict = null;
    });
    widget.onChanged?.call();
  }

  Future<void> _resetField(MetadataField f) async {
    await MetadataOverrideStore.resetField(widget.mediaKey, f);
    if (!mounted) return;
    setState(() {
      _expectedRev = MetadataOverrideStore.revisionOf(widget.mediaKey);
      _conflict = null;
    });
    widget.onChanged?.call();
  }

  Widget _fieldRow(MetadataField f, String label, TextEditingController ctrl, {int maxLines = 1, bool numeric = false}) {
    final locked = MetadataOverrideStore.forItem(widget.mediaKey)?[f];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(
            locked != null ? Icons.lock_rounded : Icons.lock_open_rounded,
            size: 16,
            color: locked != null ? VyseColors.accent : VyseColors.textFaint,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: ownText(
              locked != null ? '$label (${locked.source})' : label,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          if (locked != null)
            Pressable(
              focusRadius: 8,
              onTap: () => _resetField(f),
              builder: (context, hovered, _) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: ownText('Reset', style: TextStyle(fontSize: 12, color: VyseColors.accent, fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              controller: ctrl,
              maxLines: maxLines,
              keyboardType: numeric ? TextInputType.number : TextInputType.text,
            ),
          ),
          const SizedBox(width: 8),
          GlassIconButton(
            icon: Icons.check_rounded,
            label: tr('Save'),
            size: 40,
            onTap: () {
              final raw = ctrl.text.trim();
              final val = numeric ? (int.tryParse(raw) ?? raw) : raw;
              _saveField(f, val);
            },
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = Layout.isPhone(context) ? 16.0 : 22.0;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: ownText(
                    'Metadata Locks',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: VyseColors.text),
                  ),
                ),
                GlassIconButton(
                  icon: Icons.close_rounded,
                  label: tr('Close'),
                  size: 38,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ]),
              if (_conflict != null) ...[
                const SizedBox(height: 8),
                ownText(_conflict!, style: TextStyle(fontSize: 12.5, color: VyseColors.alert)),
              ],
              const SizedBox(height: 14),
              _fieldRow(MetadataField.title, 'Title', _titleCtrl),
              _fieldRow(MetadataField.year, 'Year', _yearCtrl, numeric: true),
              _fieldRow(MetadataField.synopsis, 'Synopsis', _synCtrl, maxLines: 4),
              _fieldRow(MetadataField.posterUrl, 'Poster URL', _posterCtrl),
            ]),
          ),
        ),
      ),
    );
  }
}
