import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

class TerminalScreen extends StatefulWidget {
  const TerminalScreen({super.key});

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  // Client instance
  MqttServerClient? client;
  final List<String> _logs = [];
  bool _isConnected = false;
  final ScrollController _scrollController = ScrollController();
  
  // HiveMQ Cloud Config
  final String broker = 'ea1e6dd1ad7243e19048dd1d61caf72b.s2.eu.hivemq.cloud';
  final int port = 8884; // Secure WebSocket
  final String username = 'mqtt_usr1';
  final String password = 'WGFqFL4MtQnX5';

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    client?.disconnect();
    super.dispose();
  }

  Future<void> _connect() async {
    final clientId = 'app_term_${DateTime.now().millisecondsSinceEpoch}';
    
    // Setup for Secure TCP (MQTTS) - Standard for Native Apps
    client = MqttServerClient(broker, clientId);
    client!.port = 8883; // Standard MQTTS Port
    client!.useWebSocket = false; 
    client!.secure = true; 
    client!.securityContext = SecurityContext.defaultContext;
    client!.logging(on: true);
    client!.keepAlivePeriod = 20;
    
    // Auth
    final connMess = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .authenticateAs(username, password)
        .startClean() 
        .withWillQos(MqttQos.atLeastOnce);
    client!.connectionMessage = connMess;

    try {
      _addLog("Connecting to HiveMQ Cloud (WSS/8884)...", Colors.yellow);
      await client!.connect();
    } on Exception catch (e) {
      _addLog("Conn Error: $e", Colors.red);
      client!.disconnect();
    }

    if (client!.connectionStatus!.state == MqttConnectionState.connected) {
      setState(() => _isConnected = true);
      _addLog("Connected to Cloud!", Colors.green);
      
      const topic = 'inn/monitor';
      client!.subscribe(topic, MqttQos.atMostOnce);
      
      client!.updates!.listen((List<MqttReceivedMessage<MqttMessage?>> c) {
        final recMess = c[0].payload as MqttPublishMessage;
        final pt = MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
        _addLog(pt, Colors.greenAccent);
      });
    } else {
      _addLog("Failed: ${client!.connectionStatus}", Colors.red);
      client!.disconnect();
    }
  }

  void _addLog(String msg, Color color) {
    if (!mounted) return;
    setState(() {
      final now = DateFormat('HH:mm:ss').format(DateTime.now());
      _logs.add("[$now] $msg");
      if (_logs.length > 200) _logs.removeAt(0);
    });
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text("Cloud Terminal", style: TextStyle(color: Colors.green)),
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.green),
        actions: [
           IconButton(
            icon: Icon(_isConnected ? Icons.link_off : Icons.link),
            onPressed: () {
               if (_isConnected) {
                 client?.disconnect();
                 setState(() => _isConnected = false);
               } else {
                 _connect();
               }
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () => setState(() => _logs.clear()),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(8.0),
        child: ListView.builder(
          controller: _scrollController,
          itemCount: _logs.length,
          itemBuilder: (context, index) {
            return Text(
              _logs[index],
              style: GoogleFonts.firaCode(color: Colors.greenAccent, fontSize: 12),
            );
          },
        ),
      ),
    );
  }
}
