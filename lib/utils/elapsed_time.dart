/// Time since this was created, or since [since].
///
/// A [Stopwatch] may stand still while the device sleeps, and the clock may be
/// set back, so the longer of the two counts.
class ElapsedTime {
  ElapsedTime({DateTime? since}) : _since = since ?? DateTime.now();

  final DateTime _since;
  final Stopwatch _stopwatch = Stopwatch()..start();

  Duration get elapsed {
    final awake = _stopwatch.elapsed;
    final clock = DateTime.now().difference(_since);
    return awake > clock ? awake : clock;
  }
}
