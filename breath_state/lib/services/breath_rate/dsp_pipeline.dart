import 'dart:collection';
import 'dart:math' as math;
import 'dart:developer' as developer;

/// Second-order IIR Butterworth Band-Pass Filter
class ButterworthBandPassFilter {
  final double fs; // Sampling frequency
  final double f_low;
  final double f_high;

  late List<double> _b; // Numerator coefficients
  late List<double> _a; // Denominator coefficients

  late double _x1 = 0, _x2 = 0;
  late double _y1 = 0, _y2 = 0;

  ButterworthBandPassFilter({
    required this.fs,
    required this.f_low,
    required this.f_high,
  }) {
    _designFilter();
  }

  /// Design a Butterworth band-pass filter using bilinear transform
  void _designFilter() {
    // Critical frequencies (normalized)
    final wl = 2 * math.pi * f_low / fs;
    final wh = 2 * math.pi * f_high / fs;

    // For a second-order band-pass Butterworth:
    // Low-pass prototype with cutoff at geometric mean
    final wc = math.sqrt(wl * wh);
    final bw = wh - wl;

    // Bilinear transformation coefficients
    final C = 1 / math.tan(bw / 2);
    final D = 2 * math.cos(wc);

    _b = [
      1 / (1 + C),
      0,
      -1 / (1 + C),
    ];

    _a = [
      1,
      -D / (1 + C),
      (1 - C) / (1 + C),
    ];
  }

  /// Apply filter to a single input sample
  double filter(double x) {
    final y = _b[0] * x + _b[1] * _x1 + _b[2] * _x2 - _a[1] * _y1 - _a[2] * _y2;

    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;

    return y;
  }

  void reset() {
    _x1 = _x2 = _y1 = _y2 = 0;
  }
}

/// Moving Average Baseline Subtractor
class MovingAverageBaseline {
  late Queue<double> _window;
  final int windowSize;
  double _sum = 0;

  MovingAverageBaseline({required this.windowSize}) {
    _window = Queue<double>();
  }

  /// Subtract moving average baseline from input
  double process(double value) {
    _window.addLast(value);
    _sum += value;

    if (_window.length > windowSize) {
      final removed = _window.removeFirst();
      _sum -= removed;
    }

    final baseline = _sum / _window.length;
    return value - baseline;
  }

  void reset() {
    _window.clear();
    _sum = 0;
  }
}

/// Adaptive Peak Detector
class PeakDetector {
  final double thresholdFactor;
  final int minInterPeakSamples;

  int _lastPeakIndex = -9999;
  int _sampleIndex = 0;
  final List<double> _signalBuffer = [];

  PeakDetector({
    this.thresholdFactor = 0.5,
    this.minInterPeakSamples = 50,
  });

  /// Detect if current sample is a peak
  bool detectPeak(double value, double mean, double stdDev) {
    _signalBuffer.add(value);
    final threshold = mean + thresholdFactor * stdDev;

    bool isPeak = false;
    if (value > threshold && (_sampleIndex - _lastPeakIndex >= minInterPeakSamples)) {
      isPeak = true;
      _lastPeakIndex = _sampleIndex;
    }

    _sampleIndex++;
    return isPeak;
  }

  /// Get statistics of buffered signal
  Map<String, double> getStatistics() {
    if (_signalBuffer.isEmpty) {
      return {'mean': 0, 'stdDev': 0};
    }

    final mean = _signalBuffer.reduce((a, b) => a + b) / _signalBuffer.length;
    final variance = _signalBuffer.fold<double>(
      0,
      (sum, val) => sum + math.pow(val - mean, 2),
    ) / _signalBuffer.length;
    final stdDev = math.sqrt(variance);

    return {'mean': mean, 'stdDev': stdDev};
  }

  void reset() {
    _signalBuffer.clear();
    _lastPeakIndex = -9999;
    _sampleIndex = 0;
  }
}

/// Complete DSP Pipeline for respiratory signal processing
class DSPPipeline {
  final double samplingRate;
  final double respiratoryBandLow;
  final double respiratoryBandHigh;

  late ButterworthBandPassFilter _bandPassFilter;
  late MovingAverageBaseline _baselineSubtractor;
  late PeakDetector _peakDetector;

  final List<int> _peakIndices = [];
  final List<double> _filteredBuffer = [];
  int _sampleCount = 0;

  // Derived metrics
  double _instantaneousRR = 0;
  double _tidalVolume = 0;
  double _ieRatio = 1.0;

  DSPPipeline({
    required this.samplingRate,
    required this.respiratoryBandLow,
    required this.respiratoryBandHigh,
  }) {
    _bandPassFilter = ButterworthBandPassFilter(
      fs: samplingRate,
      f_low: respiratoryBandLow,
      f_high: respiratoryBandHigh,
    );

    _baselineSubtractor = MovingAverageBaseline(
      windowSize: (samplingRate * 5).toInt(), // 5-second window
    );

    _peakDetector = PeakDetector(
      thresholdFactor: 0.5,
      minInterPeakSamples: (samplingRate * 0.5).toInt(), // Min 0.5s between peaks
    );
  }

  /// Process a single input sample through the pipeline
  Map<String, double>? process(double rawValue) {
    // Step 1: Band-pass filtering
    final filtered = _bandPassFilter.filter(rawValue);

    // Step 2: Baseline subtraction
    final baselineSubtracted = _baselineSubtractor.process(filtered);

    _filteredBuffer.add(baselineSubtracted);
    _sampleCount++;

    // Step 3: Peak detection (need buffer of statistics)
    if (_filteredBuffer.length >= 50) {
      final stats = _peakDetector.getStatistics();
      final isPeak = _peakDetector.detectPeak(
        baselineSubtracted,
        stats['mean']!,
        stats['stdDev']!,
      );

      if (isPeak) {
        _peakIndices.add(_sampleCount);
        _computeMetrics();

        // Return metrics only on detected peak
        if (_peakIndices.length >= 2) {
          return {
            'respirationRate': _instantaneousRR,
            'tidalVolume': _tidalVolume,
            'ieRatio': _ieRatio,
          };
        }
      }
    }

    return null;
  }

  /// Compute respiratory metrics from detected peaks
  void _computeMetrics() {
    if (_peakIndices.length < 2) return;

    // Instantaneous respiration rate from inter-peak interval
    final lastTwoPeaks = _peakIndices.sublist(math.max(0, _peakIndices.length - 2));
    final interPeakSamples = (lastTwoPeaks[1] - lastTwoPeaks[0]).toDouble();
    final interPeakSeconds = interPeakSamples / samplingRate;
    _instantaneousRR = 60.0 / interPeakSeconds; // BPM

    // Tidal Volume proxy: integral of filtered signal between peaks
    if (_peakIndices.length >= 2) {
      final startIdx = _peakIndices[_peakIndices.length - 2];
      final endIdx = math.min(_peakIndices[_peakIndices.length - 1], _filteredBuffer.length - 1);

      if (startIdx < endIdx && startIdx >= 0 && endIdx < _filteredBuffer.length) {
        double integral = 0;
        for (int i = startIdx; i < endIdx; i++) {
          integral += _filteredBuffer[i].abs();
        }
        _tidalVolume = integral / (endIdx - startIdx);
      }
    }

    // Simplified I/E ratio (can be improved with zero-crossing detection)
    _ieRatio = 1.1; // Placeholder; implement zero-crossing for better accuracy
  }

  void reset() {
    _bandPassFilter.reset();
    _baselineSubtractor.reset();
    _peakDetector.reset();
    _filteredBuffer.clear();
    _peakIndices.clear();
    _sampleCount = 0;
  }
}
