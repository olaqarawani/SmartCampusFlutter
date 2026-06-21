import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

class PdrStep {
  final int totalSteps;
  final double stepLengthMeters;

  const PdrStep({
    required this.totalSteps,
    required this.stepLengthMeters,
  });
}

/// Walking state machine.
/// idle      → no recent rhythmic activity
/// confirming → peaks detected but cadence not yet established
/// walking   → confirmed walking; steps are emitted
enum _WalkPhase { idle, confirming, walking }

class PdrService {
  // ── Sensor stream ──
  // We use the RAW accelerometer (which always includes gravity and is always
  // available — the compass uses the same stream successfully) and remove the
  // gravity/DC component ourselves with a slow high-pass. This is far more
  // robust than `userAccelerometer`, which on some devices delivers no data (or
  // delivers gravity-laden data whose magnitude never drops, so peaks never
  // release and ZERO steps are counted — the exact symptom seen on-device).

  // ── High-pass (gravity removal) ──
  // Slow EMA tracks the DC level (≈9.8 m/s² gravity, or ≈0 if the stream were
  // already gravity-free). `dyn = |accel| − DC` then oscillates around 0 with
  // each footfall, regardless of the stream's gravity semantics.
  static const double _gravityAlpha = 0.02; // ~0.2 Hz cutoff at 50 Hz
  static const double _smoothAlpha = 0.35; // light low-pass on the dynamic part

  // ── Peak detection (on the high-passed magnitude) ──
  // Normal indoor walking produces ~1.5–4 m/s² dynamic peaks; gentle walking can
  // be ~1.0. Threshold 1.0 catches gentle walking — false positives are rejected
  // by the cadence window + the 3-peak confirmation gate below.
  static const double _stepThreshold = 1.0;
  static const double _releaseThreshold = 0.4;
  // Dynamic peaks above this are drops/knocks, not footsteps.
  static const double _maxHumanPeak = 8.0;

  // ── Cadence window: ~50–170 steps/min ──
  static const double _stepMinInterval = 0.40; // seconds
  static const double _stepMaxInterval = 1.20; // seconds
  // After this silence the walking rhythm is considered broken. Kept short so the
  // marker STOPS promptly when the user stops (a stray peak after a pause needs
  // fresh 3-peak re-confirmation rather than continuing the old walk).
  static const double _walkingTimeoutSeconds = 1.5;

  // Require this many consecutive rhythmic peaks before accepting any step.
  // 3 (not 2): two coincidental in-cadence jitter peaks while standing were
  // enough to FALSELY confirm "walking". Three sustained in-cadence peaks is
  // very unlikely from standing jitter but trivial for real walking — and the
  // withheld peaks are BACKFILLED on confirmation, so no real steps are lost.
  // The live marker is also pinned by the seed-settle window during this first
  // ~1.5 s, so real walking is not visibly delayed.
  static const int _confirmPeaksRequired = 3;

  // One-time warm-up at sensor start: build the gravity baseline (and absorb any
  // phone handling) before detecting steps, so the counter doesn't tick up while
  // standing still right after navigation starts. ~0.3 s at the 20 ms stream.
  static const int _warmupSamples = 15;

  // ── Step length model ──
  // Conservative default: the marker should prefer to LAG slightly rather than
  // run AHEAD of the user (an ahead marker takes wrong branches at junctions /
  // stairs). 0.60 m is a safe under-estimate for indoor walking; a fresh Wi-Fi
  // fix re-anchors the exact along-corridor position. Tune via Test-7 if needed.
  static const double _minStepLengthMeters = 0.45;
  static const double _maxStepLengthMeters = 0.85;
  static const double _defaultStepLengthMeters = 0.60;

  StreamSubscription<AccelerometerEvent>? _accelSub;

  _WalkPhase _phase = _WalkPhase.idle;
  int _cadencePeaks = 0;
  bool _wasAbove = false;
  double _peakValue = 0.0;

  double _gravityMag = 0.0;
  bool _hasGravity = false;
  double _smoothedDyn = 0.0;
  bool _hasSmoothedDyn = false;

  DateTime? _lastPeakTime;
  DateTime? _lastAcceptedStepTime;
  int _stepCount = 0;

  // ── Diagnostics (read live by Test 11) ──
  double _lastRawMag = 0.0;
  int _sampleCount = 0;

  double _calibratedStepLength = _defaultStepLengthMeters;

  void Function(PdrStep step)? _onStep;
  bool _running = false;

  /// Debug hook: fires on every detected peak (accepted=step emitted, or
  /// rejected with a [reason]). Lets Test 11 show why motion is/ isn't counted.
  void Function(double peak, bool accepted, String? reason)? onPeakEvent;

  int get stepCount => _stepCount;
  bool get running => _running;
  double get stepLength => _calibratedStepLength;

  // Live diagnostic getters.
  double get lastRawMag => _lastRawMag;
  double get lastDynMag => _smoothedDyn; // high-passed magnitude (detector input)
  double get gravityMag => _gravityMag;
  int get sampleCount => _sampleCount;
  double get stepThreshold => _stepThreshold;
  double get releaseThreshold => _releaseThreshold;
  String get phaseLabel => switch (_phase) {
        _WalkPhase.idle => 'idle',
        _WalkPhase.confirming => 'confirming',
        _WalkPhase.walking => 'walking',
      };

  /// Calibrate the central stride from a measured walk (Test 7).
  void calibrateStepLength(double metersPerStep) {
    if (metersPerStep.isNaN || metersPerStep <= 0) return;
    _calibratedStepLength = metersPerStep
        .clamp(_minStepLengthMeters, _maxStepLengthMeters)
        .toDouble();
  }

  void start(void Function(PdrStep step) onStep) {
    if (_running) return;
    _onStep = onStep;
    _running = true;
    resetSteps();

    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen(_handleAccel, onError: (e) {
      debugPrint('[PDR] accelerometer error: $e');
    });
  }

  @visibleForTesting
  void startForTesting(void Function(PdrStep step) onStep) {
    if (_running) return;
    _onStep = onStep;
    _running = true;
    resetSteps();
  }

  void stop() {
    _running = false;
    _accelSub?.cancel();
    _accelSub = null;
    _onStep = null;
  }

  void resetSteps() {
    _stepCount = 0;
    _cadencePeaks = 0;
    _phase = _WalkPhase.idle;
    _lastPeakTime = null;
    _lastAcceptedStepTime = null;
    _wasAbove = false;
    _peakValue = 0.0;
    _gravityMag = 0.0;
    _hasGravity = false;
    _smoothedDyn = 0.0;
    _hasSmoothedDyn = false;
    _sampleCount = 0;
  }

  void _handleAccel(AccelerometerEvent e) {
    handleAccelerationSample(e.x, e.y, e.z);
  }

  @visibleForTesting
  void handleAccelerationSample(
    double x,
    double y,
    double z, {
    DateTime? sampleTime,
  }) {
    _sampleCount++;
    final rawMag = sqrt(x * x + y * y + z * z);
    _lastRawMag = rawMag;

    // High-pass: track the DC/gravity level slowly, subtract it.
    if (!_hasGravity) {
      _gravityMag = rawMag;
      _hasGravity = true;
    } else {
      // Converge FAST during warm-up (running mean) so the baseline locks onto
      // gravity + any start-up handling instead of lagging and producing a
      // phantom dynamic bump; settle to the slow cutoff afterwards.
      final ga = _sampleCount <= _warmupSamples
          ? max(_gravityAlpha, 1.0 / _sampleCount)
          : _gravityAlpha;
      _gravityMag += ga * (rawMag - _gravityMag);
    }
    final dyn = rawMag - _gravityMag;

    if (!_hasSmoothedDyn) {
      _smoothedDyn = dyn;
      _hasSmoothedDyn = true;
    } else {
      _smoothedDyn += _smoothAlpha * (dyn - _smoothedDyn);
    }

    final mag = _smoothedDyn;
    final now = sampleTime ?? DateTime.now();

    // Warm-up: build the baseline but don't look for steps yet (one-time at
    // sensor start). This is what stops the counter rising while standing still.
    if (_sampleCount <= _warmupSamples) {
      _wasAbove = false;
      return;
    }

    if (mag > _stepThreshold && !_wasAbove) {
      _wasAbove = true;
      _peakValue = mag;
    } else if (mag > _stepThreshold && _wasAbove) {
      _peakValue = max(_peakValue, mag);
    } else if (mag < _releaseThreshold && _wasAbove) {
      _wasAbove = false;
      if (_peakValue > _maxHumanPeak) {
        onPeakEvent?.call(_peakValue, false, 'too large (${_peakValue.toStringAsFixed(1)} > $_maxHumanPeak) — knock/drop');
        _hardReset(now);
        return;
      }
      _handlePeak(now, _peakValue);
    }
  }

  void _handlePeak(DateTime now, double peak) {
    final previousPeak = _lastPeakTime;
    _lastPeakTime = now;

    if (previousPeak == null) {
      _phase = _WalkPhase.confirming;
      _cadencePeaks = 1;
      onPeakEvent?.call(peak, false, 'first peak — confirming');
      return;
    }

    final dt = now.difference(previousPeak).inMilliseconds / 1000.0;

    // Long silence → rhythm broken; restart from scratch.
    if (dt > _walkingTimeoutSeconds) {
      _phase = _WalkPhase.idle;
      _cadencePeaks = 1;
      _lastAcceptedStepTime = null;
      onPeakEvent?.call(peak, false, 'gap ${dt.toStringAsFixed(2)}s > ${_walkingTimeoutSeconds}s — rhythm reset');
      return;
    }

    // Outside cadence window → not a footstep rhythm.
    if (dt < _stepMinInterval || dt > _stepMaxInterval) {
      _phase = _WalkPhase.idle;
      _cadencePeaks = 1;
      onPeakEvent?.call(peak, false, 'cadence ${dt.toStringAsFixed(2)}s out of [$_stepMinInterval,$_stepMaxInterval]s');
      return;
    }

    _cadencePeaks++;

    // ── Confirmation gate ──
    if (_phase != _WalkPhase.walking) {
      if (_cadencePeaks >= _confirmPeaksRequired) {
        _phase = _WalkPhase.walking;
        // Backfill the withheld confirmation peaks so short walks aren't
        // under-counted.
        const backfill = _confirmPeaksRequired - 1;
        for (var i = 0; i < backfill; i++) {
          _stepCount++;
          _onStep?.call(PdrStep(
            totalSteps: _stepCount,
            stepLengthMeters: _estimateStepLength(dt, peak),
          ));
        }
        _stepCount++;
        _lastAcceptedStepTime = now;
        onPeakEvent?.call(peak, true, 'confirmed walking (+${backfill + 1})');
        _onStep?.call(PdrStep(
          totalSteps: _stepCount,
          stepLengthMeters: _estimateStepLength(dt, peak),
        ));
        return;
      } else {
        _phase = _WalkPhase.confirming;
        onPeakEvent?.call(peak, false, 'confirming $_cadencePeaks/$_confirmPeaksRequired');
        return;
      }
    }

    // ── Already walking — emit one step per in-cadence peak ──
    final lastAccepted = _lastAcceptedStepTime;
    if (lastAccepted != null) {
      final sinceAccepted =
          now.difference(lastAccepted).inMilliseconds / 1000.0;
      if (sinceAccepted < _stepMinInterval) {
        onPeakEvent?.call(peak, false, 'duplicate (${sinceAccepted.toStringAsFixed(2)}s)');
        return;
      }
      if (sinceAccepted > _walkingTimeoutSeconds) {
        _phase = _WalkPhase.idle;
        _cadencePeaks = 1;
        _lastAcceptedStepTime = null;
        onPeakEvent?.call(peak, false, 'stopped — reset');
        return;
      }
    }

    _stepCount++;
    _lastAcceptedStepTime = now;
    onPeakEvent?.call(peak, true, 'step');
    _onStep?.call(PdrStep(
      totalSteps: _stepCount,
      stepLengthMeters: _estimateStepLength(dt, peak),
    ));
  }

  double _estimateStepLength(double cadenceSeconds, double peak) {
    final cadenceFactor = ((_stepMaxInterval - cadenceSeconds) /
            (_stepMaxInterval - _stepMinInterval))
        .clamp(0.0, 1.0);
    final peakFactor =
        ((peak - _stepThreshold) / (_maxHumanPeak - _stepThreshold))
            .clamp(0.0, 1.0);

    final length = _calibratedStepLength +
        0.08 * cadenceFactor +
        0.04 * peakFactor -
        0.06 * (1.0 - cadenceFactor);
    return length.clamp(_minStepLengthMeters, _maxStepLengthMeters).toDouble();
  }

  void _hardReset(DateTime now) {
    _cadencePeaks = 0;
    _phase = _WalkPhase.idle;
    _lastPeakTime = now;
    _lastAcceptedStepTime = null;
  }
}
