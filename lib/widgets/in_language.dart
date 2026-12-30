import 'package:flutter/widgets.dart';

import '../data/catalog/local_text.dart';
import '../data/catalog/tmdb.dart' show Media;

/// A card of [media], drawn again when what it is called in the interface's language, or its
/// poster, comes after it was drawn ([Media.shown], [Media.poster]).
class InLanguage extends StatefulWidget {
  const InLanguage({super.key, required this.media, required this.builder});
  final Media media;
  final WidgetBuilder builder;

  @override
  State<InLanguage> createState() => _InLanguageState();
}

class _InLanguageState extends State<InLanguage> {
  (String, String?) _drawn = ('', null);

  @override
  void initState() {
    super.initState();
    LocalText.changed.addListener(_look);
    LocalText.want(widget.media);
  }

  @override
  void didUpdateWidget(InLanguage old) {
    super.didUpdateWidget(old);
    if (old.media.key != widget.media.key) LocalText.want(widget.media);
  }

  @override
  void dispose() {
    LocalText.changed.removeListener(_look);
    super.dispose();
  }

  (String, String?) get _now => (LocalText.title(widget.media), LocalText.poster(widget.media));

  void _look() {
    if (mounted && _now != _drawn) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _drawn = _now;
    return widget.builder(context);
  }
}
