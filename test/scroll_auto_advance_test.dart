import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/scroll_auto_advance.dart';

void main() {
  test('does not accumulate before reaching the bottom edge', () {
    expect(
      nextEndScrollAccum(current: 0, pixels: 500, maxScrollExtent: 1000, delta: 120),
      0,
    );
    expect(
      nextEndScrollAccum(current: 24, pixels: 980, maxScrollExtent: 1000, delta: 120),
      0,
    );
  });

  test('accumulates downward wheel or overscroll at the bottom edge until threshold', () {
    var acc = nextEndScrollAccum(current: 0, pixels: 1000, maxScrollExtent: 1000, delta: 30);
    expect(acc, 30);
    expect(acc >= endScrollAdvanceThreshold, isFalse);

    acc = nextEndScrollAccum(current: acc, pixels: 996, maxScrollExtent: 1000, delta: 24);
    expect(acc, 54);
    expect(acc >= endScrollAdvanceThreshold, isTrue);
  });

  test('works for short chapters where maxScrollExtent is 0', () {
    final acc = nextEndScrollAccum(current: 0, pixels: 0, maxScrollExtent: 0, delta: 60);
    expect(acc >= endScrollAdvanceThreshold, isTrue);
  });

  test('resets on upward scroll or moving away from bottom', () {
    expect(
      nextEndScrollAccum(current: 40, pixels: 1000, maxScrollExtent: 1000, delta: -10),
      0,
    );
    expect(shouldResetEndScroll(pixels: 950, maxScrollExtent: 1000), isTrue);
    expect(shouldResetEndScroll(pixels: 980, maxScrollExtent: 1000), isFalse);
    expect(shouldResetEndScroll(pixels: 0, maxScrollExtent: 0), isFalse);
  });
}
