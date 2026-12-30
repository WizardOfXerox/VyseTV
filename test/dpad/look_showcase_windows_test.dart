// The main pages on a desktop and a tablet-sized window: bed/showcase.dart.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'bed/showcase.dart';
import 'harness.dart';

void main() => showcaseTests(TargetPlatform.windows, const [Screens.desktop, Screen('tablet', Size(900, 1100))], also: const [Screen('window', Size(700, 480))]);
