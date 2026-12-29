import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/catalog/local_text.dart';
import '../data/catalog/tmdb.dart' show Media;

/// A plot or a story in the interface's language (LocalText): the text's room is kept while it is
/// looked for, and the English shows when that takes long.
class Story extends StatefulWidget {
  const Story({super.key, required this.text, this.about, required this.builder});

  /// The English.
  final String text;

  /// Whose plot [text] is: TMDB may have it in the language. (Leave out for any other text.)
  final Media? about;
  final Widget Function(BuildContext context, String text) builder;

  @override
  State<Story> createState() => _StoryState();
}

class _StoryState extends State<Story> {
  String? _said;
  Timer? _patience;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(Story old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.about?.key != widget.about?.key) _find();
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  void _find() {
    final ask = ++_asked;
    _patience?.cancel();
    // (nothing to look for: a text of the interface's own goes through as it is)
    _said = widget.text.isEmpty && widget.about == null ? '' : LocalText.of(widget.text);
    if (_said != null) return;
    _patience = Timer(const Duration(milliseconds: 1500), () => _show(ask, widget.text));
    LocalText.say(widget.text, about: widget.about).then((s) {
      _patience?.cancel();
      _show(ask, s);
    });
  }

  void _show(int ask, String text) {
    if (mounted && ask == _asked && _said != text) setState(() => _said = text);
  }

  @override
  Widget build(BuildContext context) {
    final said = _said;
    return said != null ? widget.builder(context, said) : Visibility.maintain(visible: false, child: widget.builder(context, widget.text));
  }
}
