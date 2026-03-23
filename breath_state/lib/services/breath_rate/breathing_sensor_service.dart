import 'dart:async';
import 'dart:developer' as developer;
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'dsp_pipeline.dart';

/// Enum to select between BLE breathing sensor and microphone fallback
enum SensorMode { bleSensor, microphone }

/// Represents a single breathing sensor sample
class BreatingSensorSample {
  final int timestamp;
  final double effortValue; // Raw sensor voltage
  final double respirationRate; // BPM
  final double tidalVolume; // Proxy measure
  final double inExRatio; // Inhale/Exhale duration ratio

  BreatingSensorSample({
    required this.timestamp,
    required this.effortValue,
    required this.respirationRate,
    required this.tidalVolume,
    required this.inExRatio,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp,
        'effort': effortValue,
        'respirationRate': respirationRate,
        'tidalVolume': tidalVolume,
        'ieRatio': inExRatio,
      };
}

class BreathingSensorService {
  final FlutterReactiveBle _ble = FlutterReactiveBle();

  // SniffLogic BLE UUIDs
  static const String sniffLogicServiceUuid = '12345678-1234-1234-1234-123456789abc';
  static const String sniffLogicCharacteristicUuid = '87654321-4321-4321-4321-cba987654321';

  late StreamSubscription<DiscoveredDevice> _scanSubscription;
  late StreamSubscription<List<int>> _characteristicSubscription;

  final StreamController<BreatingSensorSample> _sampleController =
      StreamController<BreatingSensorSample>.broadcast();

  late DSPPipeline _dspPipeline;
  QualifiedCharacteristic? _connectedCharacteristic;
  SensorMode _currentMode = SensorMode.microphone;

  Stream<BreatingSensorSample> get sampleStream => _sampleController.stream;
  SensorMode get currentMode => _currentMode;

  BreathingSensorService() {
    _dspPipeline = DSPPipeline(
      samplingRate: 100.0, // Example: 100 Hz
      respiratoryBandLow: 0.1,
      respiratoryBandHigh: 0.5,
    );
  }

  /// Scan for available BLE breathing sensors
  Future<List<DiscoveredDevice>> scanForSensors({Duration timeout = const Duration(seconds: 5)}) async {
    final devices = <DiscoveredDevice>[];

    _scanSubscription = _ble.scanForDevices(
      withServices: [Uuid.parse(sniffLogicServiceUuid)],
      scanMode: ScanMode.balanced,
    ).listen(
      (device) {
        if (!devices.any((d) => d.id == device.id)) {
          devices.add(device);
          developer.log('Found breathing sensor: ${device.name} (${device.id})');
        }
      },
      onError: (error) {
        developer.log('Scan error: $error');
      },
    );

    await Future.delayed(timeout);
    await _scanSubscription.cancel();
    return devices;
  }

  /// Connect to a specific BLE breathing sensor
  Future<bool> connectToSensor(String deviceId) async {
    try {
      _connectedCharacteristic = QualifiedCharacteristic(
        serviceId: Uuid.parse(sniffLogicServiceUuid),
        characteristicId: Uuid.parse(sniffLogicCharacteristicUuid),
        deviceId: deviceId,
      );

      _characteristicSubscription = _ble.subscribeToCharacteristic(_connectedCharacteristic!).listen(
        (data) {
          _processBreathingData(data);
        },
        onError: (error) {
          developer.log('Characteristic subscription error: $error');
          _currentMode = SensorMode.microphone;
        },
      );

      _currentMode = SensorMode.bleSensor;
      developer.log('Connected to breathing sensor: $deviceId');
      return true;
    } catch (e) {
      developer.log('Connection error: $e');
      _currentMode = SensorMode.microphone;
      return false;
    }
  }

  /// Process raw BLE breathing sensor data
  void _processBreathingData(List<int> rawData) {
    try {
      // Parse SniffLogic packet: 2-byte header + effort values
      if (rawData.length < 4) return;

      // Extract signed 16-bit effort value (example byte layout)
      final effortValue = _bytesToSignedInt16(rawData, 2);
      final normalizedEffort = effortValue * 0.000183105; // Scale factor

      // Pass through DSP pipeline
      final processed = _dspPipeline.process(normalizedEffort);

      if (processed != null) {
        final sample = BreatingSensorSample(
          timestamp: DateTime.now().millisecondsSinceEpoch,
          effortValue: normalizedEffort,
          respirationRate: processed['respirationRate'],
          tidalVolume: processed['tidalVolume'],
          inExRatio: processed['ieRatio'],
        );

        _sampleController.add(sample);
        developer.log('Breath sample: ${sample.respirationRate.toStringAsFixed(2)} BPM');
      }
    } catch (e) {
      developer.log('Data processing error: $e');
    }
  }

  /// Helper to convert signed 16-bit integer from bytes
  int _bytesToSignedInt16(List<int> bytes, int offset) {
    final byte1 = bytes[offset];
    final byte2 = bytes[offset + 1];
    final combined = byte1 | (byte2 << 8);
    // Convert to signed if necessary
    if (combined > 32767) {
      return combined - 65536;
    }
    return combined;
  }

  /// Disconnect from sensor
  Future<void> disconnect() async {
    await _characteristicSubscription.cancel();
    _currentMode = SensorMode.microphone;
    developer.log('Disconnected from breathing sensor');
  }

  /// Fallback to microphone mode
  void useMicrophoneFallback() {
    _currentMode = SensorMode.microphone;
    developer.log('Switched to microphone mode (sensor not available)');
  }

  void dispose() {
    _sampleController.close();
    _scanSubscription.cancel();
    _characteristicSubscription.cancel();
  }
}
