import 'package:flutter/material.dart';

import '../../core/lang.dart';
import '../../core/theme.dart';
import '../../data/trackers/library_import.dart';
import '../../data/trackers/tracker.dart';
import '../common.dart';
import '../liquid.dart';

/// Reads what's on [id] and, once you say so, brings it into VyseTV.
Future<void> importFromTracker(BuildContext context, TrackerId id) async {
  final n = await showVyseDialog<int>(context: context, barrierDismissible: false, builder: (_) => _ImportDialog(id: id));
  if (n == null || !context.mounted) return;
  showToast(
    context,
    ownText(n == 0 ? tr('Nothing new from {label}', {'label': id.label}) : trn(n, 'Brought in {n} from {label}', 'Brought in {n} from {label}', {'label': id.label}), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    icon: Icons.download_done_rounded,
  );
}

String _watchlist(TrackerId id) => switch (id) {
  TrackerId.trakt => 'watchlist',
  TrackerId.simkl || TrackerId.anilist => tr('plan to watch, watching and on hold lists'),
  TrackerId.wetrakr => tr('Planning list'),
};

class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.id});
  final TrackerId id;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  ImportPlan? _plan;
  String? _error;
  bool _busy = false, _list = true, _watched = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _plan = null;
      _error = null;
    });
    try {
      final p = await LibraryImport.plan(widget.id);
      if (mounted) setState(() => _plan = p);
    } catch (e) {
      if (mounted) setState(() => _error = tr("Couldn't read your {label} lists: {e}", {'label': widget.id.label, 'e': e}));
    }
  }

  Future<void> _import() async {
    final p = _plan;
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final n = await LibraryImport.apply(p, list: _list, watched: _watched);
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) setState(() => _error = tr('The import stopped part-way: {e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _choice(String title, String subtitle, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
    value: value,
    onChanged: _busy ? null : (v) => setState(() => onChanged(v ?? false)),
    activeColor: VyseColors.accent,
    checkColor: Colors.black,
    contentPadding: EdgeInsets.zero,
    dense: true,
    controlAffinity: ListTileControlAffinity.leading,
    title: ownText(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
    subtitle: ownText(subtitle, style: TextStyle(color: VyseColors.textDim, fontSize: 12.5)),
  );

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: VyseColors.textDim, height: 1.5);
    final p = _plan, label = widget.id.label;
    final nothing = p != null && p.isEmpty;
    return VyseAlertDialog(
      backgroundColor: VyseColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: Text(tr('Import from {label}', {'label': label}), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (p == null && _error == null) ...[
              Text(tr('Reading your {label} lists…', {'label': label}), style: dim),
              const SizedBox(height: 16),
              SizedBox(height: 3, child: LinearProgressIndicator(color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .10))),
            ] else if (nothing)
              Text(tr('Everything on {label} is already in VyseTV.', {'label': label}), style: dim)
            else if (p != null) ...[
              Text(trn(p.found, 'Found {n} titles on {label}. Nothing there changes.', 'Found {n} titles on {label}. Nothing there changes.', {'label': label}), style: dim),
              const SizedBox(height: 8),
              if (p.list.isNotEmpty)
                _choice(
                  tr('My List'),
                  trn(p.list.length, '{n} from your {watchlist}. New ones there keep coming in.', '{n} from your {watchlist}. New ones there keep coming in.', {'watchlist': _watchlist(widget.id)}),
                  _list,
                  (v) => _list = v,
                ),
              if (p.history.isNotEmpty || p.resume.isNotEmpty || p.watched.isNotEmpty)
                _choice(
                  tr('History and Continue watching'),
                  [
                    if (p.watched.isNotEmpty)
                      (p.watched.length == LibraryImport.libraryCap ? trn(p.watched.length, '{n} with films or episodes watched there (the newest), ticked here', '{n} with films or episodes watched there (the newest), ticked here') : trn(p.watched.length, '{n} with films or episodes watched there, ticked here', '{n} with films or episodes watched there, ticked here')),
                    if (p.history.isNotEmpty) (p.history.length == LibraryImport.historyCap ? trn(p.history.length, '{n} watched (the newest)', '{n} watched (the newest)') : trn(p.history.length, '{n} watched', '{n} watched')),
                    if (p.resume.isNotEmpty) trn(p.resume.length, '{n} to pick up where you left off', '{n} to pick up where you left off'),
                  ].join(', '),
                  _watched,
                  (v) => _watched = v,
                ),
              if (_busy) ...[
                const SizedBox(height: 12),
                SizedBox(height: 3, child: LinearProgressIndicator(color: VyseColors.accent, backgroundColor: VyseColors.ink.withValues(alpha: .10))),
              ],
            ],
            if (_error != null) ...[
              if (p != null) const SizedBox(height: 12),
              ownText(_error!, style: const TextStyle(color: Color(0xFFFF8A8C), fontSize: 13, height: 1.4)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  // all caught up: still follow the watchlist from here on
                  if (nothing) LibraryImport.apply(p, list: true, watched: false).ignore();
                  Navigator.pop(context);
                },
          child: ownText(nothing ? tr('Close') : tr('Cancel')),
        ),
        if (_error != null && p == null) TextButton(onPressed: _load, child: Text(tr('Try again'))),
        if (p != null && !nothing)
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VyseColors.accent, foregroundColor: VyseColors.onAccent),
            onPressed: _busy || !(_list && p.list.isNotEmpty || _watched && (p.history.isNotEmpty || p.resume.isNotEmpty || p.watched.isNotEmpty))
                ? null
                : _import,
            child: Text(tr('Import'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
      ],
    );
  }
}
