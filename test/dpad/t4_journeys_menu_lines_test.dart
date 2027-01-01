// The TV player's menus, line by line: from every control of every line, Down goes to the very
// next line and Up to the one before, whichever side of the column its buttons are on. (A tester,
// 2027-01-01: "in the subtitles menu i go to hide like the subtitles border, it just skips it".
// Outline's buttons stand at the right, and the rows around it have some at the left.)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/dpad/dpad_traversal.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';
import 'package:vyse_tv/screens/player/tv_menus.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

/// A line of a column: how high it stands, what it is called, and its controls.
class _Line {
  _Line(this.top, this.name);
  final double top;
  final String name;
  final stops = <FocusNode>[];
}

/// The titled line [node] is on; a control with no title of its own (a colour) goes by its height.
(double, String) _lineOf(FocusNode node) {
  Element? at;
  var name = '';
  node.context!.visitAncestorElements((e) {
    final w = e.widget;
    if (w is TvRail) return false;
    final title = switch (w) {
      MenuRow() => w.title,
      MenuStepper() => w.title,
      MenuChoice() => w.title,
      _ => null,
    };
    if (title != null) (at, name) = (e, title);
    return at == null;
  });
  if (at == null) return (node.rect.center.dy, 'at ${node.rect.center.dy.round()}');
  final box = at!.renderObject! as RenderBox;
  return (box.localToGlobal(box.size.center(Offset.zero)).dy, name);
}

TvRail? _railOf(FocusNode? n) => n?.context?.findAncestorWidgetOfExactType<TvRail>();

/// Every place Up or Down passes a line by, in every column on screen.
Future<List<String>> _skips(WidgetTester t, FocusScopeNode scope) async {
  final out = <String>[];
  for (final rail in t.widgetList<TvRail>(find.byType(TvRail)).toList()) {
    if (rail.itemBuilder != null) continue;
    List<_Line> lines() {
      final byKey = <String, _Line>{};
      for (final n in Dpad.stopsIn(scope).where((n) => _railOf(n)?.title == rail.title)) {
        final (y, name) = _lineOf(n);
        byKey.putIfAbsent('$name ${y.round()}', () => _Line(y, name)).stops.add(n);
      }
      return byKey.values.toList()..sort((a, b) => a.top.compareTo(b.top));
    }

    final all = lines();
    for (var i = 0; i < all.length; i++) {
      for (var k = 0; k < all[i].stops.length; k++) {
        for (final down in [true, false]) {
          final to = down ? i + 1 : i - 1;
          if (to < 0 || to >= all.length) continue;
          Dpad.giveFocus(all[i].stops[k]);
          await Bed.settle(t, rounds: 1);
          down ? await Bed.down(t) : await Bed.up(t);
          await Bed.settle(t, rounds: 1);
          final now = FocusManager.instance.primaryFocus;
          if (now != null && all[to].stops.contains(now)) continue;
          final got = now == null || _railOf(now)?.title != rail.title ? 'out of the column' : _lineOf(now).$2;
          out.add('${rail.title}: ${down ? 'Down' : 'Up'} from ${all[i].name} [$k] should reach ${all[to].name}, went to $got');
        }
      }
    }
  }
  return out;
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  final tv = OnScreens([Screens.tv]);

  String key() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Pressable>()?.tooltip ?? '';

  for (final (name, box) in const [('Subtitles (C)', 0), ('Subtitles (C)', 50), ('Audio', 0), ('Settings (S)', 0)]) {
    testWidgets('$name${box > 0 ? ' with a box' : ''}: no line is passed by', (t) async {
      AppSettings.subtitleBackground.set(box);
      addTearDown(() => AppSettings.subtitleBackground.set(0));
      await Bed.openPlayer(t);
      await Bed.down(t);
      for (var i = 0; i < 12 && key() != name; i++) {
        await Bed.right(t);
      }
      expect(key(), name);
      await Bed.ok(t);
      await Bed.settle(t, rounds: 2);
      final scope = FocusManager.instance.primaryFocus!.nearestScope!;
      final skips = await _skips(t, scope);
      final titles = [for (final r in t.widgetList<TvRail>(find.byType(TvRail))) r.title];
      expect(skips, isEmpty, reason: 'in the columns $titles');
      expect(t.takeException(), isNull);
      await Bed.back(t);
      await Bed.closePlayer(t);
    }, variant: tv);
  }

  testWidgets('the outline is reached from the box choices, and taken off there', (t) async {
    AppSettings.subtitleBackground.set(0);
    AppSettings.subtitleOutline.set(5);
    addTearDown(() => AppSettings.subtitleOutline.set(AppSettings.subtitleOutline.fallback));
    await Bed.openPlayer(t);
    await Bed.down(t);
    await Bed.right(t);
    expect(key(), 'Subtitles (C)');
    await Bed.ok(t);
    await Bed.settle(t, rounds: 2);
    await Bed.focus(t, find.descendant(of: find.byWidgetPredicate((w) => w is MenuChoice && w.title == 'Box'), matching: find.byType(Pressable)).first);
    await Bed.down(t);
    expect(_lineOf(FocusManager.instance.primaryFocus!).$2, 'Outline');
    await Bed.ok(t);
    expect(AppSettings.subtitleOutline.value, 0, reason: 'straight onto its minus');
    await Bed.back(t);
    await Bed.closePlayer(t);
  }, variant: tv);
}
