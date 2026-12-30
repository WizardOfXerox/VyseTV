// What Liquid Glass adds to a phone's page (bed/cost.dart counts it): it has to stay next to nothing,
// as a phone draws all of it again for every frame of a scroll.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/details/details_page.dart';

import 'bed/cost.dart';
import 'harness.dart';

int liveBlurs(WidgetTester t) {
  var n = 0;
  void look(Layer? l) {
    if (l is BackdropFilterLayer) n++;
    if (l is ContainerLayer) {
      for (var c = l.firstChild; c != null; c = c.nextSibling) {
        look(c);
      }
    }
  }

  look(t.binding.renderViews.first.debugLayer);
  return n;
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.android));
  tearDown(() => AppSettings.liquidGlass.set(false));

  final pages = <String, Future<void> Function(WidgetTester t)>{
    'Home': Bed.pumpShell,
    'a title': (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    },
    'Discover': (t) async {
      await Bed.pumpShell(t);
      await Bed.openSection(t, 'discover');
    },
  };
  for (final page in pages.entries) {
    testWidgets('${page.key}: no live blur, and hardly more to draw than without the look', (t) async {
      final of = <bool, SceneCost>{};
      for (final on in const [false, true]) {
        AppSettings.liquidGlass.set(on);
        await t.pumpWidget(const SizedBox());
        await page.value(t);
        await Bed.settle(t, rounds: 4);
        final c = of[on] = sceneCost(t);
        debugPrint('COST ${page.key} glass $on: live blurs ${liveBlurs(t)}, gradients ${c.gradients}, off-screen ${c.saveLayers}, draws ${c.draws}, clips ${c.roundClips}, weight ${c.weight.toStringAsFixed(2)}');
        if (on) expect(liveBlurs(t), 0);
      }
      expect(of[true]!.gradients - of[false]!.gradients, lessThanOrEqualTo(8));
      expect(of[true]!.weight, lessThan(of[false]!.weight * 1.15 + .2));
    }, variant: OnScreens([Screens.phone]));
  }
}
