import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'dart:developer' as developer;

/// Computes cross-correlation between two time series
class CrossCorrelationAnalyzer {
  /// Compute cross-correlation at specified lag
  static double computeCorrelationAtLag(
    List<double> signal1,
    List<double> signal2,
    int lag,
  ) {
    if (signal1.isEmpty || signal2.isEmpty || lag >= signal1.length) {
      return 0.0;
    }

    // Trim signals to common length
    final len = math.min(signal1.length - lag, signal2.length);
    if (len <= 0) return 0.0;

    // Compute means
    double mean1 = 0, mean2 = 0;
    for (int i = 0; i < len; i++) {
      mean1 += signal1[i + lag];
      mean2 += signal2[i];
    }
    mean1 /= len;
    mean2 /= len;

    // Compute correlation coefficient
    double cov = 0, var1 = 0, var2 = 0;
    for (int i = 0; i < len; i++) {
      final d1 = signal1[i + lag] - mean1;
      final d2 = signal2[i] - mean2;
      cov += d1 * d2;
      var1 += d1 * d1;
      var2 += d2 * d2;
    }

    final denom = math.sqrt(var1 * var2);
    if (denom == 0) return 0.0;

    return cov / denom;
  }

  /// Find optimal lag for maximum correlation
  static int findOptimalLag(List<double> signal1, List<double> signal2, int maxLag) {
    double maxCorr = -2.0;
    int optimalLag = 0;

    for (int lag = 0; lag <= maxLag; lag++) {
      final corr = computeCorrelationAtLag(signal1, signal2, lag);
      if (corr > maxCorr) {
        maxCorr = corr;
        optimalLag = lag;
      }
    }

    return optimalLag;
  }

  /// Compute coherence score (0-100) between HR and breathing
  static double computeCoherenceScore(
    List<int> rrIntervals, // RR intervals in ms
    List<double> breathingRate, // Breathing rate over time
  ) {
    if (rrIntervals.length < 30 || breathingRate.length < 30) {
      return 0.0;
    }

    // Convert RR intervals to heart rate (bpm)
    final hrBpm = rrIntervals.map((rr) => 60000.0 / rr).toList();

    // Find optimal lag (max lag = 10 seconds at typical sampling)
    final maxLag = math.min(10, math.min(hrBpm.length, breathingRate.length) ~/ 10);
    final optimalLag = findOptimalLag(hrBpm, breathingRate, maxLag);

    // Compute correlation at optimal lag
    final correlation = computeCorrelationAtLag(hrBpm, breathingRate, optimalLag);

    // Normalize to 0-100 scale
    final score = ((correlation + 1.0) / 2.0) * 100.0;

    developer.log('Coherence score: ${score.toStringAsFixed(1)}%, Lag: ${optimalLag}ms');

    return score.clamp(0.0, 100.0);
  }
}

/// Coherence Score Arc Gauge Widget
class CoherenceGaugeWidget extends StatelessWidget {
  final double coherenceScore; // 0 to 100
  final double size;

  const CoherenceGaugeWidget({
    required this.coherenceScore,
    this.size = 200,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: CoherenceGaugePainter(
          score: coherenceScore,
          size: size,
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Coherence',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Text(
                '${coherenceScore.toStringAsFixed(0)}%',
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom painter for coherence gauge
class CoherenceGaugePainter extends CustomPainter {
  final double score; // 0 to 100
  final double size;

  CoherenceGaugePainter({
    required this.score,
    required this.size,
  });

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final center = Offset(canvasSize.width / 2, canvasSize.height / 2);
    final radius = (size - 20) / 2;

    // Draw background arc (270 degrees)
    final startAngle = math.pi; // Start at left
    final sweepAngle = (3 * math.pi) / 2; // 270 degrees

    // Background arc
    final bgPaint = Paint()
      ..color = Colors.grey.shade300
      ..strokeWidth = 12.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      bgPaint,
    );

    // Calculate fill angle based on score
    final fillAngle = (sweepAngle * score) / 100.0;

    // Determine color based on score
    Color gaugeColor;
    if (score >= 70) {
      gaugeColor = Colors.green;
    } else if (score >= 40) {
      gaugeColor = Colors.amber;
    } else {
      gaugeColor = Colors.red;
    }

    // Filled arc
    final fillPaint = Paint()
      ..color = gaugeColor
      ..strokeWidth = 12.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      fillAngle,
      false,
      fillPaint,
    );

    // Draw center circle
    final centerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    canvas.drawCircle(center, radius - 18, centerPaint);

    // Draw border circle
    final borderPaint = Paint()
      ..color = Colors.grey.shade400
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    canvas.drawCircle(center, radius - 18, borderPaint);
  }

  @override
  bool shouldRepaint(CoherenceGaugePainter oldDelegate) {
    return oldDelegate.score != score;
  }
}

/// Material Design 3 Recording Screen (Aim 4 redesign)
class RecordingScreenMD3 extends StatefulWidget {
  const RecordingScreenMD3({super.key});

  @override
  State<RecordingScreenMD3> createState() => _RecordingScreenMD3State();
}

class _RecordingScreenMD3State extends State<RecordingScreenMD3>
    with TickerProviderStateMixin {
  late AnimationController _breathingRingController;
  double _coherenceScore = 0.0;
  double _heartRate = 0.0;
  double _breathingRate = 0.0;
  double _rmssd = 0.0;

  @override
  void initState() {
    super.initState();
    _breathingRingController = AnimationController(
      duration: const Duration(seconds: 6),
      vsync: this,
    )..repeat();
  }

  @override
  void dispose() {
    _breathingRingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recording Session'),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              // Breathing Ring Animation
              _BreathingRingWidget(
                animation: _breathingRingController,
              ),
              const SizedBox(height: 32),

              // Coherence Score
              CoherenceGaugeWidget(
                coherenceScore: _coherenceScore,
                size: 200,
              ),
              const SizedBox(height: 24),

              // Metric Cards
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _MetricCard(
                    label: 'Heart Rate',
                    value: _heartRate.toStringAsFixed(0),
                    unit: 'bpm',
                    icon: Icons.favorite,
                  ),
                  _MetricCard(
                    label: 'Breathing Rate',
                    value: _breathingRate.toStringAsFixed(1),
                    unit: 'bpm',
                    icon: Icons.air,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _MetricCard(
                    label: 'RMSSD',
                    value: _rmssd.toStringAsFixed(0),
                    unit: 'ms',
                    icon: Icons.show_chart,
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Control Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  FilledButton.tonal(
                    onPressed: () {},
                    child: const Text('Stop'),
                  ),
                  FilledButton(
                    onPressed: () {},
                    child: const Text('Export'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Animated breathing ring
class _BreathingRingWidget extends StatelessWidget {
  final Animation<double> animation;

  const _BreathingRingWidget({required this.animation});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        // Scale from 0.8 to 1.2 over the animation cycle
        final scale = 0.9 + (animation.value * 0.4);

        return Transform.scale(
          scale: scale,
          child: Container(
            width: 160,
            height: 160,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 4,
              ),
            ),
            child: Center(
              child: Text(
                animation.value < 0.5 ? 'Inhale' : 'Exhale',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Reusable metric card widget
class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final IconData icon;

  const _MetricCard({
    required this.label,
    required this.value,
    required this.unit,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Icon(icon, size: 28),
            const SizedBox(height: 8),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(width: 4),
                Text(
                  unit,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
