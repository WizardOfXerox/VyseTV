/// Minimum downward scroll / overscroll (logical pixels) past the end of a
/// chapter before automatically loading the next chapter.
const double endScrollAdvanceThreshold = 48.0;

/// Updates the accumulated downward scroll distance at the bottom of a chapter.
///
/// Works identically for mouse-wheel [PointerScrollEvent] deltas, touch drags,
/// and trackpad overscrolls, including short chapters where `maxScrollExtent == 0`.
double nextEndScrollAccum({
  required double current,
  required double pixels,
  required double maxScrollExtent,
  required double delta,
  double edgeTolerance = 8.0,
}) {
  if (delta < 0) return 0.0;
  if (pixels < maxScrollExtent - edgeTolerance) return 0.0;
  return delta > 0 ? current + delta : current;
}

/// True when the reader is already sitting at the bottom of a chapter and the
/// user scrolled further down enough to advance.
bool shouldResetEndScroll({
  required double pixels,
  required double maxScrollExtent,
  double resetDistance = 32.0,
}) => pixels < maxScrollExtent - resetDistance;
