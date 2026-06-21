import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/pdr_service.dart';

// PdrService now consumes the RAW accelerometer (gravity included) and removes
// gravity with a high-pass, so these tests feed realistic raw data: a 9.8 m/s²
// gravity baseline with a short acceleration bump per footstep.
const double _g = 9.8;

void main() {
  group('PdrService diagnostic scenarios', () {
    test('stationary sensor noise does not emit steps', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);

      pdr.startForTesting(steps.add);
      // Phone lying still: gravity on Z + tiny noise.
      for (var i = 0; i < 500; i++) {
        pdr.handleAccelerationSample(
          0.08,
          -0.05,
          _g + 0.06,
          sampleTime: start.add(Duration(milliseconds: i * 20)),
        );
      }
      pdr.stop();

      expect(steps, isEmpty, reason: 'No movement should mean no PDR movement.');
    });

    test('isolated hand-shake spikes do not look like walking', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      pdr.startForTesting(steps.add);
      var sample = _warmup(pdr, start, 0);

      // 4 bumps spaced 1.8 s apart — outside the cadence window, never confirms.
      for (var spike = 0; spike < 4; spike++) {
        _sendStep(pdr, start: start, sampleIndex: sample, cadenceSamples: 90);
        sample += 90;
      }
      pdr.stop();

      expect(steps.length, lessThanOrEqualTo(1),
          reason: 'Isolated spikes should not be confirmed as walking.');
    });

    test('rhythmic walking emits stable step lengths after confirmation gate',
        () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      pdr.startForTesting(steps.add);
      var sample = _warmup(pdr, start, 0);

      for (var pulse = 0; pulse < 8; pulse++) {
        _sendStep(pdr, start: start, sampleIndex: sample); // 560 ms cadence
        sample += 28;
      }
      pdr.stop();

      expect(steps.length, inInclusiveRange(3, 8));
      expect(steps.last.totalSteps, steps.length);
      for (final step in steps) {
        expect(step.stepLengthMeters, inInclusiveRange(0.45, 0.85));
      }
    });

    test('walking state resets after a long stop', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      pdr.startForTesting(steps.add);
      var sample = _warmup(pdr, start, 0);

      for (var pulse = 0; pulse < 5; pulse++) {
        _sendStep(pdr, start: start, sampleIndex: sample);
        sample += 28;
      }

      sample += 150; // 3 seconds of silence.
      final stepsBeforeStop = steps.length;

      // A single rhythmic peak after the long gap must NOT resume walking (its
      // dt exceeds the walking timeout → rhythm reset, no step).
      _sendStep(pdr, start: start, sampleIndex: sample);
      pdr.stop();

      expect(steps.length, stepsBeforeStop,
          reason: 'After a stop, one isolated peak should not resume walking.');
    });

    test('large drop or knock peak resets cadence instead of counting a step',
        () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      pdr.startForTesting(steps.add);
      var sample = _warmup(pdr, start, 0);

      for (var i = 0; i < 3; i++) {
        _sendStep(pdr,
            start: start, sampleIndex: sample, bumpAmp: 35.0); // knock
        sample += 28;
      }
      pdr.stop();

      expect(steps, isEmpty);
    });

    test('the high-pass works whether or not the stream carries gravity', () {
      // Same walking bumps but with NO gravity baseline (gravity-free stream).
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      pdr.startForTesting(steps.add);
      // Warm up around a ~0 baseline (gravity-free stream).
      for (var i = 0; i < 15; i++) {
        pdr.handleAccelerationSample(0, 0, 0.0,
            sampleTime: start.add(Duration(milliseconds: i * 20)));
      }
      var sample = 15;
      for (var pulse = 0; pulse < 8; pulse++) {
        _sendStep(pdr,
            start: start, sampleIndex: sample, gravity: 0.0); // no gravity
        sample += 28;
      }
      pdr.stop();

      expect(steps.length, inInclusiveRange(3, 8),
          reason: 'Detection must not depend on gravity being present.');
    });
  });
}

// Feeds ~0.3 s of gravity baseline so the high-pass settles before any step.
int _warmup(PdrService pdr, DateTime start, int sampleIndex) {
  for (var i = 0; i < 15; i++) {
    pdr.handleAccelerationSample(0, 0, _g,
        sampleTime: start.add(Duration(milliseconds: (sampleIndex + i) * 20)));
  }
  return sampleIndex + 15;
}

// One realistic footstep: a short acceleration bump on top of [gravity], then
// baseline for the rest of the cadence window.
void _sendStep(
  PdrService pdr, {
  required DateTime start,
  required int sampleIndex,
  int cadenceSamples = 28,
  double bumpAmp = 3.5,
  double gravity = _g,
}) {
  final profile = <double>[
    0.40 * bumpAmp,
    0.85 * bumpAmp,
    bumpAmp,
    0.70 * bumpAmp,
    0.30 * bumpAmp,
    0.0,
  ];
  for (var i = 0; i < cadenceSamples; i++) {
    final bump = i < profile.length ? profile[i] : 0.0;
    pdr.handleAccelerationSample(
      0,
      0,
      gravity + bump,
      sampleTime: start.add(Duration(milliseconds: (sampleIndex + i) * 20)),
    );
  }
}
