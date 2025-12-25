import 'dart:async';
import 'dart:convert';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:flutter/foundation.dart';

class MqttService {
  static final MqttService _instance = MqttService._internal();
  static MqttService get instance => _instance;

  MqttServerClient? _client;
  bool _isConnected = false;
  
  // Connection Status Stream
  final _connectionStateController = StreamController<bool>.broadcast();
  Stream<bool> get connectionStateStream => _connectionStateController.stream;
  bool get isConnected => _isConnected;

  MqttService._internal();

  Future<void> connect() async {
    if (_isConnected) return;

    final server = 'ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud';
    final port = 8883;
    final clientIdentifier = 'flutter_app_${DateTime.now().millisecondsSinceEpoch}';

    _client = MqttServerClient.withPort(server, clientIdentifier, port);
    _client!.secure = true;
    _client!.onBadCertificate = (dynamic cert) => true; 
    _client!.keepAlivePeriod = 20;
    _client!.onConnected = _onConnected;
    _client!.onDisconnected = _onDisconnected;
    
    // HiveMQ specific settings
    _client!.setProtocolV311();

    final connMessage = MqttConnectMessage()
        .withClientIdentifier(clientIdentifier)
        .withWillTopic('inn/monitor')
        .withWillMessage('App Disconnected')
        .startClean()
        .withWillQos(MqttQos.atLeastOnce);
    
    _client!.connectionMessage = connMessage;

    try {
      print('[MQTT] Connecting...');
      await _client!.connect('mqtt_usr1', 'WGFqFL4MtQnX5');
    } catch (e) {
      print('[MQTT] Connection Exception: $e');
      _client!.disconnect();
    }
  }

  void _onConnected() {
    print('[MQTT] Connected');
    _isConnected = true;
    _connectionStateController.add(true);
  }

  void _onDisconnected() {
    print('[MQTT] Disconnected');
    _isConnected = false;
    _connectionStateController.add(false);
  }

  void publish(String topic, Map<String, dynamic> jsonPayload) {
    if (!_isConnected || _client == null) {
      print('[MQTT] Not connected, attempting to reconnect...');
      connect().then((_) {
        if (_isConnected) _publishInternal(topic, jsonPayload);
      });
    } else {
      _publishInternal(topic, jsonPayload);
    }
  }
  
  void subscribeToMonitor(Function(String) onMessage) {
    if (!_isConnected || _client == null) {
         // Queue or just simple check? For now, if not connected, try connect
         connect(); 
    }
    
    _client!.subscribe('inn/monitor', MqttQos.atLeastOnce);
    
    _client!.updates!.listen((List<MqttReceivedMessage<MqttMessage?>>? c) {
      final recMess = c![0].payload as MqttPublishMessage;
      final pt = MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
      
      if (c[0].topic == 'inn/monitor') {
         onMessage(pt);
      }
    });
  }

  void _publishInternal(String topic, Map<String, dynamic> jsonPayload) {
    final builder = MqttClientPayloadBuilder();
    builder.addString(jsonEncode(jsonPayload));
    _client!.publishMessage(topic, MqttQos.atLeastOnce, builder.payload!);
    print('[MQTT] Published to $topic: $jsonPayload');
  }
}
