// The main pages on a phone: bed/showcase.dart.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;

import 'bed/showcase.dart';
import 'harness.dart';

void main() => showcaseTests(TargetPlatform.android, const [Screens.phone], also: const [Screen('sideways', Size(844, 390))]);
