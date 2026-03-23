import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'eeg_dsp_pipeline.dart';

/// Represents a single EEG sample from Muse headband
class EegSample {
  final int timestamp; // Unix microseconds
  final double tp9; // Temporal lobe left
  final double af7; // Frontal lobe left
  final double af8; // Frontal lobe right
  final double tp10; // Temporal lobe right
  final int sequenceNumber;

  EegSample({
    required this.timestamp,
    required this.tp9,
    required this.af7,
    required this.af8,
    required this.tp10,
    required this.sequenceNumber,
  });

  List<double> toChannelArray() => [tp9, af7, af8, tp10];

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp,
        'tp9': tp9,
        'af7': af7,
        'af8': af8,
        'tp10': tp10,
        'seq': sequenceNumber,
      };
}

/// Band power metrics computed from EEG
class BandPowerMetrics {
  final double delta; // 1-4 Hz
  final double theta; // 4-8 Hz
  final double alpha; // 8-13 Hz
  final double beta; // 13-30 Hz
  final double relaxationIndex; // (alpha + theta) / beta
  final int timestamp;

  BandPowerMetrics({
    required this.delta,
    required this.theta,
    required this.alpha,
    required this.beta,
    required this.timestamp,
  }) : relaxationIndex = (alpha + theta) / (beta > 0 ? beta : 0.0001);

  Map<String, dynamic> toJson() => {
        'delta': delta,
        'theta': theta,
        'alpha': alpha,
        'beta': beta,
        'relaxationIndex': relaxationIndex,
        'timestamp': timestamp,
      };
}

/// Muse EEG headband service over BLE
class MuseService {
  final FlutterReactiveBle _ble = FlutterReactiveBle();

  // Muse BLE UUIDs (standard unofficial protocol)
  static const String museServiceUuid = '0xfe8d'; // Muse Control Service
  static const String eegCharacteristicUuid = '273e0001-4c4d-454d-96be-f03bac821358';

  late StreamSubscription<List<int>> _eegSubscription;
  QualifiedCharacteristic? _eegCharacteristic;

  final StreamController<EegSample> _eegSampleController = StreamController<EegSample>.broadcast();
  final StreamController<BandPowerMetrics> _bandPowerController =
      StreamController<BandPowerMetrics>.broadcast();

  late EegDspPipeline _dspPipeline;
  int _lastSequenceNumber = -1;
  int _droppedPackets = 0;

  Stream<EegSample> get eegStream => _eegSampleController.stream;
  Stream<BandPowerMetrics> get bandPowerStream => _bandPowerController.stream;

  MuseService() {
    _dspPipeline = EegDspPipeline(
      samplingRate: 256.0,
      fftSize: 256,
    );
  }

  /// Scan for Muse headbands
  Future<List<DiscoveredDevice>> scanForMuse({Duration timeout = const Duration(seconds: 5)}) async {
    final devices = <DiscoveredDevice>[];

    final subscription = _ble.scanForDevices(
      withServices: [Uuid.parse(museServiceUuid)],
      scanMode: ScanMode.balanced,
    ).listen(
      (device) {
        if (device.name.toLowerCase().contains('muse') &&
            !devices.any((d) => d.id == device.id)) {
          devices.add(device);
          developer.log('Found Muse: ${device.name} (${device.id})');
        }
      },
      onError: (error) {
        developer.log('Muse scan error: $error');
      },
    );

    await Future.delayed(timeout);
    await subscription.cancel();
    return devices;
  }

  /// Connect to Muse headband
  Future<bool> connectToMuse(String deviceId) async {
    try {
      _eegCharacteristic = QualifiedCharacteristic(
        serviceId: Uuid.parse(museServiceUuid),
        characteristicId: Uuid.parse(eegCharacteristicUuid),
        deviceId: deviceId,
      );

      _eegSubscription = _ble.subscribeToCharacteristic(_eegCharacteristic!).listen(
        (data) {
          _processEegPacket(data);
        },
        onError: (error) {
          developer.log('EEG subscription error: $error');
        },
      );

      developer.log('Connected to Muse: $deviceId');
      return true;
    } catch (e) {
      developer.log('Muse connection error: $e');
      return false;
    }
  }

  /// Parse and process raw Muse EEG packet
  /// Format: 2-byte sequence number + five 10-bit ADC samples (packed in 10 bytes)
  void _processEegPacket(List<int> rawData) {
    try {
      if (rawData.length < 12) {
        developer.log('Invalid EEG packet length: ${rawData.length}');
        return;
      }

      // Parse sequence number (big-endian)
      final seqNumber = (rawData[0] << 8) | rawData[1];

      // Detect dropped packets
      if (_lastSequenceNumber >= 0 && seqNumber != (_lastSequenceNumber + 1) % 65536) {
        _droppedPackets++;
        developer.log('Dropped EEG packet detected. Total dropped: $_droppedPackets');
      }
      _lastSequenceNumber = seqNumber;

      // Unpack five 10-bit ADC samples from 10 bytes
      // Each channel is 10 bits, packed into the 10-byte payload
      final samples = _unpack10BitSamples(rawData.sublist(2, 12));

      if (samples.length != 4) {
        developer.log('Failed to unpack EEG samples');
        return;
      }

      // Convert ADC counts to microvolts using Muse calibration factor
      final muVPerLSB = 0.48828125; // Muse voltage scale
      final voltages = samples.map((adc) => adc.toDouble() * muVPerLSB).toList();

      final eegSample = EegSample(
        timestamp: DateTime.now().microsecondsSinceEpoch,
        tp9: voltages[0],
        af7: voltages[1],
        af8: voltages[2],
        tp10: voltages[3],
        sequenceNumber: seqNumber,
      );

      _eegSampleController.add(eegSample);
      developer.log('EEG sample: TP9=${voltages[0].toStringAsFixed(1)} uV');

      // Process through DSP pipeline
      final bandPower = _dspPipeline.process(voltages);
      if (bandPower != null) {
        _bandPowerController.add(bandPower);
        developer.log('Relaxation Index: ${bandPower.relaxationIndex.toStringAsFixed(2)}');
      }
    } catch (e) {
      developer.log('EEG packet processing error: $e');
    }
  }

  /// Unpack 4 channels of 10-bit data from 10-byte payload
  /// Muse packs 10-bit samples: Ch1[9:0], Ch2[9:0], Ch3[9:0], Ch4[9:0]
  List<int> _unpack10BitSamples(List<int> data) {
    try {
      if (data.length != 10) return [];

      // Byte-level unpacking for Muse EEG format
      final ch1 = ((data[0] << 2) | ((data[1] >> 6) & 0x03)) & 0x3FF;
      final ch2 = (((data[1] & 0x3F) << 4) | ((data[2] >> 4) & 0x0F)) & 0x3FF;
      final ch3 = (((data[2] & 0x0F) << 6) | ((data[3] >> 2) & 0x3F)) & 0x3FF;
      final ch4 = (((data[3] & 0x03) << 8) | data[4]) & 0x3FF;

      return [ch1, ch2, ch3, ch4];
    } catch (e) {
      developer.log('Unpack error: $e');
      return [];
    }
  }

  /// Disconnect from Muse
  Future<void> disconnect() async {
    await _eegSubscription.cancel();
    developer.log('Disconnected from Muse');
  }

  void dispose() {
    _eegSampleController.close();
    _bandPowerController.close();
    _eegSubscription.cancel();
  }
}
