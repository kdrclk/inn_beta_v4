
import 'dart:async';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

class ConnectionMonitor extends StatefulWidget {
  final Widget child;

  const ConnectionMonitor({super.key, required this.child});

  @override
  State<ConnectionMonitor> createState() => _ConnectionMonitorState();
}

class _ConnectionMonitorState extends State<ConnectionMonitor> {
  late StreamSubscription<DatabaseEvent> _subscription;
  bool _isConnected = true;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _subscription = FirebaseDatabase.instance.ref('.info/connected').onValue.listen((event) {
      final connected = event.snapshot.value as bool? ?? false;
      
      // İlk açılışta hemen hata göstermemek için
      if (!_isInitialized) {
        _isInitialized = true;
        _isConnected = connected;
        if (mounted) setState(() {});
        return;
      }

      if (connected != _isConnected) {
        if (mounted) {
          setState(() {
            _isConnected = connected;
          });
          // SnackBar logic removed as per user request
        }
      }
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
