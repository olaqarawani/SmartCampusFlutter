import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/pdr_service.dart';

void main() {
  group('PdrService diagnostic scenarios', () {
    test('stationary sensor noise does not emit steps', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);

      pdr.startForTesting(steps.add);
      for (var i = 0; i < 500; i++) {
        pdr.handleAccelerationSample(
          0.08,
          -0.05,
          0.06,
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
      var sample = 0;

      pdr.startForTesting(steps.add);
      for (var spike = 0; spike < 4; spike++) {
        _sendPulse(
          pdr,
          start: start,
          sampleIndex: sample,
          peakMagnitude: 10.0,
        );
        sample += 90;
      }
      pdr.stop();

      expect(
        steps.length,
        lessThanOrEqualTo(1),
        reason:
            'A few isolated spikes may warm up cadence, but should not rapidly move the marker.',
      );
    });

    test('rhythmic walking emits stable step lengths after confirmation gate', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      var sample = 0;

      pdr.startForTesting(steps.add);
      for (var pulse = 0; pulse < 8; pulse++) {
        _sendPulse(
          pdr,
          start: start,
          sampleIndex: sample,
          peakMagnitude: 10.0,
        );
        sample += 28; // 560 ms cadence at 50 Hz.
      }
      pdr.stop();

      expect(steps.length, inInclusiveRange(3, 8));
      expect(steps.last.totalSteps, steps.length);
      for (final step in steps) {
        // Production stride model range (widened from 0.38–0.62; default 0.65).
        expect(step.stepLengthMeters, inInclusiveRange(0.45, 0.85));
      }
    });

    test('walking state resets after a long stop', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);
      var sample = 0;

      pdr.startForTesting(steps.add);
      for (var pulse = 0; pulse < 5; pulse++) {
        _sendPulse(pdr, start: start, sampleIndex: sample);
        sample += 28;
      }

      sample += 150; // 3 seconds of silence.
      final stepsBeforeStop = steps.length;

      for (var pulse = 0; pulse < 2; pulse++) {
        _sendPulse(pdr, start: start, sampleIndex: sample);
        sample += 28;
      }
      pdr.stop();

      expect(
        steps.length,
        stepsBeforeStop,
        reason:
            'After a stop, the first two rhythmic peaks should be confirmation only.',
      );
    });

    test('large drop or knock peak resets cadence instead of counting a step', () {
      final pdr = PdrService();
      final steps = <PdrStep>[];
      final start = DateTime(2026, 1, 1);

      pdr.startForTesting(steps.add);
      _sendPulse(pdr, start: start, sampleIndex: 0, peakMagnitude: 45.0);
      _sendPulse(pdr, start: start, sampleIndex: 28, peakMagnitude: 45.0);
      _sendPulse(pdr, start: start, sampleIndex: 56, peakMagnitude: 45.0);
      pdr.stop();

      expect(steps, isEmpty);
    });
  });
}

void _sendPulse(
  PdrService pdr, {
  required DateTime start,
  required int sampleIndex,
  double peakMagnitude = 10.0,
}) {
  const sampleMs = 20;
  pdr.handleAccelerationSample(
    peakMagnitude,
    0,
    0,
    sampleTime: start.add(Duration(milliseconds: sampleIndex * sampleMs)),
  );

  for (var i = 1; i <= 12; i++) {
    pdr.handleAccelerationSample(
      0,
      0,
      0,
      sampleTime:
          start.add(Duration(milliseconds: (sampleIndex + i) * sampleMs)),
    );
  }
}
