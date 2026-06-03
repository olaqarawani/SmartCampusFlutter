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
  // ── Peak detection (userAccelerometer = linear accel without gravity) ──
  // 1.5 m/s² is comfortably above resting noise but below typical footstep peaks.
  static const double _stepThreshold = 1.5;
  static const double _releaseThreshold = 0.5;
  // Peaks above this are drops/knocks, not footsteps.
  static const double _maxHumanPeak = 6.0;

  // ── Cadence window: 50–170 steps/min ──
  static const double _stepMinInterval = 0.45; // seconds — raised to prevent double-counting walking peaks
  static const double _stepMaxInterval = 1.20; // seconds
  // After this silence the walking rhythm is considered broken.
  static const double _walkingTimeoutSeconds = 2.0;

  // Require this many consecutive rhythmic peaks before accepting any step.
  // With 3 required, two random hand-shakes (≤ 2 peaks) can never count as a step.
  // Trade-off: the first 2 steps of each walking segment are silently consumed as
  // "warm-up" peaks, which slightly under-counts short walks but prevents all
  // false positives from wrist/hand movement.
  static const int _confirmPeaksRequired = 3;

  // ── Step length model ──
  // Widened to a realistic adult walking-stride range. The old 0.38–0.62 m
  // (default 0.50) systematically under-estimated distance — Test 7's own
  // default of 0.70 m is a strong hint the real stride is longer. Run Test 7
  // (PDR Drift) once and call calibrateStepLength() with the measured value.
  static const double _minStepLengthMeters = 0.45;
  static const double _maxStepLengthMeters = 0.85;
  static const double _defaultStepLengthMeters = 0.65;

  StreamSubscription<UserAccelerometerEvent>? _accelSub;

  _WalkPhase _phase = _WalkPhase.idle;
  int _cadencePeaks = 0;
  bool _wasAbove = false;
  double _peakValue = 0.0;
  double _smoothedMag = 0.0;
  bool _hasSmoothedMag = false;
  DateTime? _lastPeakTime;
  DateTime? _lastAcceptedStepTime;
  int _stepCount = 0;

  // Central stride estimate; the model adds/removes a small cadence/peak
  // adjustment around it. Override from a measured walk via calibrateStepLength.
  double _calibratedStepLength = _defaultStepLengthMeters;

  void Function(PdrStep step)? _onStep;
  bool _running = false;

  int get stepCount => _stepCount;
  bool get running => _running;
  double get stepLength => _calibratedStepLength;

  /// Calibrate the central stride from a measured walk (e.g. Test 7:
  /// measuredDistance / stepsTaken). Clamped to the supported range.
  void calibrateStepLength(double metersPerStep) {
    if (metersPerStep.isNaN || metersPerStep <= 0) return;
    _calibratedStepLength =
        metersPerStep.clamp(_minStepLengthMeters, _maxStepLengthMeters).toDouble();
  }

  void start(void Function(PdrStep step) onStep) {
    if (_running) return;
    _onStep = onStep;
    _running = true;
    resetSteps();

    _accelSub = userAccelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen(_handleAccel, onError: (e) {
      debugPrint('[PDR] userAccelerometer error: $e');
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
    _smoothedMag = 0.0;
    _hasSmoothedMag = false;
  }

  void _handleAccel(UserAccelerometerEvent e) {
    handleAccelerationSample(e.x, e.y, e.z);
  }

  @visibleForTesting
  void handleAccelerationSample(
    double x,
    double y,
    double z, {
    DateTime? sampleTime,
  }) {
    final rawMag = sqrt(x * x + y * y + z * z);
    if (!_hasSmoothedMag) {
      _smoothedMag = rawMag;
      _hasSmoothedMag = true;
    } else {
      // alpha=0.18: heavier smoothing than before (was 0.22).
      // This attenuates brief isolated spikes from hand-shake without
      // significantly lagging the slower, sustained walking oscillation.
      _smoothedMag = _smoothedMag + 0.18 * (rawMag - _smoothedMag);
    }

    final mag = _smoothedMag;
    final now = sampleTime ?? DateTime.now();

    if (mag > _stepThreshold && !_wasAbove) {
      _wasAbove = true;
      _peakValue = mag;
    } else if (mag > _stepThreshold && _wasAbove) {
      _peakValue = max(_peakValue, mag);
    } else if (mag < _releaseThreshold && _wasAbove) {
      _wasAbove = false;
      if (_peakValue > _maxHumanPeak) {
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
      return;
    }

    final dt = now.difference(previousPeak).inMilliseconds / 1000.0;

    // Long silence → rhythm broken; restart from scratch.
    if (dt > _walkingTimeoutSeconds) {
      _phase = _WalkPhase.idle;
      _cadencePeaks = 1;
      // Clear the last accepted step so the next walking burst can re-confirm
      // cleanly (otherwise the cadence gate below permanently rejects steps).
      _lastAcceptedStepTime = null;
      return;
    }

    // Outside cadence window → not a footstep rhythm.
    if (dt < _stepMinInterval || dt > _stepMaxInterval) {
      _phase = _WalkPhase.idle;
      _cadencePeaks = 1;
      return;
    }

    // Peak is in cadence: increment counter.
    _cadencePeaks++;

    // ── Confirmation gate ──
    // Do not emit any step until _confirmPeaksRequired rhythmic peaks have
    // been observed. A random hand-shake produces at most 1–2 such peaks,
    // so it will never pass this gate.
    if (_phase != _WalkPhase.walking) {
      if (_cadencePeaks >= _confirmPeaksRequired) {
        _phase = _WalkPhase.walking;
        // ── Backfill ──
        // The first (_confirmPeaksRequired - 1) rhythmic peaks were withheld
        // during confirmation. Now that walking is confirmed, credit them so
        // short start-stop walks (typical indoors) aren't under-counted.
        const backfill = _confirmPeaksRequired - 1;
        for (var i = 0; i < backfill; i++) {
          _stepCount++;
          _onStep?.call(PdrStep(
            totalSteps: _stepCount,
            stepLengthMeters: _estimateStepLength(dt, peak),
          ));
        }
        // The confirmation peak itself counts as the next step.
        _stepCount++;
        _lastAcceptedStepTime = now;
        _onStep?.call(PdrStep(
          totalSteps: _stepCount,
          stepLengthMeters: _estimateStepLength(dt, peak),
        ));
        return;
      } else {
        _phase = _WalkPhase.confirming;
        return;
      }
    }

    // ── Already walking — emit one step per in-cadence peak ──
    final lastAccepted = _lastAcceptedStepTime;
    if (lastAccepted != null) {
      final sinceAccepted =
          now.difference(lastAccepted).inMilliseconds / 1000.0;
      if (sinceAccepted < _stepMinInterval) return; // duplicate peak in burst
      if (sinceAccepted > _walkingTimeoutSeconds) {
        // Too long since last real step → person stopped; reset.
        _phase = _WalkPhase.idle;
        _cadencePeaks = 1;
        _lastAcceptedStepTime = null; // allow a clean re-confirm next burst
        return;
      }
    }

    _stepCount++;
    _lastAcceptedStepTime = now;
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
