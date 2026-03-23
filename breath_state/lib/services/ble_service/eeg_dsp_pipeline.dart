import 'dart:math' as math;
import 'dart:developer' as developer;
import 'muse_service.dart';

/// FFT implementation (Cooley-Tukey)
class FFT {
  static List<Complex> transform(List<Complex> input) {
    final n = input.length;
    if (n == 1) return input;

    if (n % 2 != 0) {
      throw ArgumentError('Input length must be power of 2');
    }

    final even = FFT.transform(
      List.generate(n ~/ 2, (i) => input[2 * i]),
    );

    final odd = FFT.transform(
      List.generate(n ~/ 2, (i) => input[2 * i + 1]),
    );

    final output = <Complex>[];
    for (int k = 0; k < n ~/ 2; k++) {
      final angle = -2 * math.pi * k / n;
      final twiddle = Complex(math.cos(angle), math.sin(angle));
      final t = odd[k] * twiddle;

      output.add(even[k] + t);
    }

    for (int k = 0; k < n ~/ 2; k++) {
      final angle = -2 * math.pi * k / n;
      final twiddle = Complex(math.cos(angle), math.sin(angle));
      final t = odd[k] * twiddle;

      output.add(even[k] - t);
    }

    return output;
  }
}

/// Complex number class for FFT
class Complex {
  final double real;
  final double imag;

  Complex(this.real, this.imag);

  Complex operator +(Complex other) {
    return Complex(real + other.real, imag + other.imag);
  }

  Complex operator -(Complex other) {
    return Complex(real - other.real, imag - other.imag);
  }

  Complex operator *(Complex other) {
    return Complex(
      real * other.real - imag * other.imag,
      real * other.imag + imag * other.real,
    );
  }

  double get magnitude => math.sqrt(real * real + imag * imag);
}

/// Hann windowing function
class HannWindow {
  final int size;
  late List<double> _window;

  HannWindow(this.size) {
    _window = List.generate(
      size,
      (i) => 0.5 * (1 - math.cos(2 * math.pi * i / (size - 1))),
    );
  }

  List<double> apply(List<double> signal) {
    return List.generate(size, (i) => signal[i] * _window[i]);
  }
}

/// EEG DSP Pipeline for real-time band power analysis
class EegDspPipeline {
  final double samplingRate;
  final int fftSize;

  final List<List<double>> _channelBuffers = List.generate(4, (_) => []);
  final List<HannWindow> _windows = [];

  int _sampleCount = 0;

  EegDspPipeline({
    required this.samplingRate,
    required this.fftSize,
  }) {
    for (int i = 0; i < 4; i++) {
      _windows.add(HannWindow(fftSize));
    }
  }

  /// Process EEG sample and update band power analysis
  BandPowerMetrics? process(List<double> eegVoltages) {
    if (eegVoltages.length != 4) return null;

    // Add samples to channel buffers
    for (int ch = 0; ch < 4; ch++) {
      _channelBuffers[ch].add(eegVoltages[ch]);

      // Keep buffer size at fftSize
      if (_channelBuffers[ch].length > fftSize) {
        _channelBuffers[ch].removeAt(0);
      }
    }

    _sampleCount++;

    // Compute band power once per second (256 samples at 256 Hz)
    if (_sampleCount % fftSize == 0) {
      return _computeBandPower();
    }

    return null;
  }

  /// Compute band power for all four channels
  BandPowerMetrics _computeBandPower() {
    const String tag = 'EEG_DSP';
    const int numChannels = 4;
    const double fftResolution = samplingRate / fftSize;

    double totalDelta = 0;
    double totalTheta = 0;
    double totalAlpha = 0;
    double totalBeta = 0;

    for (int ch = 0; ch < numChannels; ch++) {
      if (_channelBuffers[ch].length < fftSize) continue;

      // Apply Hann window
      final windowed = _windows[ch].apply(_channelBuffers[ch]);

      // Convert to complex form and apply FFT
      final complexInput =
          windowed.map((v) => Complex(v, 0)).toList();

      final fftOutput = FFT.transform(complexInput);

      // Extract power spectrum (magnitude squared)
      final powerSpectrum = fftOutput.map((c) => c.magnitude * c.magnitude).toList();

      // Bin indices for frequency bands
      final binDelta = (4.0 / fftResolution).toInt(); // 0-4 Hz
      final binTheta = (8.0 / fftResolution).toInt(); // 4-8 Hz
      final binAlpha = (13.0 / fftResolution).toInt(); // 8-13 Hz
      final binBeta = (30.0 / fftResolution).toInt(); // 13-30 Hz

      // Sum power in each band
      double deltaPower = 0;
      double thetaPower = 0;
      double alphaPower = 0;
      double betaPower = 0;

      for (int bin = 0; bin < fftSize ~/ 2; bin++) {
        final freq = bin * fftResolution;

        if (freq <= 4) {
          deltaPower += powerSpectrum[bin];
        } else if (freq <= 8) {
          thetaPower += powerSpectrum[bin];
        } else if (freq <= 13) {
          alphaPower += powerSpectrum[bin];
        } else if (freq <= 30) {
          betaPower += powerSpectrum[bin];
        }
      }

      totalDelta += deltaPower;
      totalTheta += thetaPower;
      totalAlpha += alphaPower;
      totalBeta += betaPower;

      developer.log(
        'Channel $ch: Delta=$deltaPower, Theta=$thetaPower, Alpha=$alphaPower, Beta=$betaPower',
        name: tag,
      );
    }

    // Normalize to relative power (average across channels)
    totalDelta /= numChannels;
    totalTheta /= numChannels;
    totalAlpha /= numChannels;
    totalBeta /= numChannels;

    // Normalize to percentage
    final totalPower = totalDelta + totalTheta + totalAlpha + totalBeta;
    if (totalPower > 0) {
      totalDelta = (totalDelta / totalPower) * 100;
      totalTheta = (totalTheta / totalPower) * 100;
      totalAlpha = (totalAlpha / totalPower) * 100;
      totalBeta = (totalBeta / totalPower) * 100;
    }

    developer.log(
      'Band Power: Delta=${totalDelta.toStringAsFixed(2)}%, '
      'Theta=${totalTheta.toStringAsFixed(2)}%, '
      'Alpha=${totalAlpha.toStringAsFixed(2)}%, '
      'Beta=${totalBeta.toStringAsFixed(2)}%',
      name: tag,
    );

    return BandPowerMetrics(
      delta: totalDelta,
      theta: totalTheta,
      alpha: totalAlpha,
      beta: totalBeta,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void reset() {
    for (int i = 0; i < 4; i++) {
      _channelBuffers[i].clear();
    }
    _sampleCount = 0;
  }
}
