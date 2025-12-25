import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:myapp/models/cihaz_model.dart';
import 'package:myapp/widgets/device_graph.dart';
import 'package:syncfusion_flutter_gauges/gauges.dart';
import 'package:rxdart/rxdart.dart';
import 'package:myapp/services/mqtt_service.dart'; // Import MQTT Service

class CihazDetayScreen extends StatefulWidget {
  final String cihazId;

  const CihazDetayScreen({super.key, required this.cihazId});

  @override
  State<CihazDetayScreen> createState() => _CihazDetayScreenState();
}

class _CihazDetayScreenState extends State<CihazDetayScreen> {
  final DatabaseReference _db = FirebaseDatabase.instance.ref();
  final ScrollController _scrollController = ScrollController();
  String? _lastCommandId;
  
  // Command Verification State
  StreamSubscription? _deviceSubscription;
  String? _pendingAction;
  int? _pendingValue;
  DateTime? _commandSentTime;

  @override
  void initState() {
    super.initState();
    _listenToDeviceUpdates();
    // Connect to MQTT for Direct Command Path
    MqttService.instance.connect();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _deviceSubscription?.cancel();
    super.dispose();
  }

  void _listenToDeviceUpdates() {
    _deviceSubscription = _db.child('cihazlar_anlik/${widget.cihazId}').onValue.listen((event) {
      if (_pendingValue == null || event.snapshot.value == null) return;
      
      final data = Map<String, dynamic>.from(event.snapshot.value as Map);
      // Assuming 'deger_birincil' holds the actuator state (0 or 1)
      final int currentState = (data['deger_birincil'] as num).toInt();

      if (currentState == _pendingValue) {
        // Verification Successful!
        final duration = DateTime.now().difference(_commandSentTime!);
        final durationSec = (duration.inMilliseconds / 1000).toStringAsFixed(1);
        
        if (mounted) {
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(
               content: Row(children: [
                 const Icon(Icons.check_circle, color: Colors.white),
                 const SizedBox(width: 8),
                 Text('$_pendingAction Başarıyla Gerçekleşti! ($durationSec sn)'),
               ]),
               backgroundColor: Colors.green,
               duration: const Duration(seconds: 3),
             )
           );
        }
        setState(() {
          _pendingAction = null;
          _pendingValue = null;
        });
      }
      else if (currentState == 255) { // ERROR STATE
         if (mounted) {
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(
               content: Row(children: [
                 const Icon(Icons.error_outline, color: Colors.white),
                 const SizedBox(width: 8),
                 const Text('İşlem Başarısız! Cihaz Hatası.'),
               ]),
               backgroundColor: Colors.red,
               duration: const Duration(seconds: 4),
             )
           );
        }
        setState(() {
          _pendingAction = null;
          _pendingValue = null;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Detaylar: ${widget.cihazId}'),
      ),
      body: StreamBuilder<List<dynamic>>(
        stream: Rx.combineLatest2(
          _db.child('cihazlar_anlik/${widget.cihazId}').onValue,
          _db.child('.info/connected').onValue,
          (DatabaseEvent deviceEvent, DatabaseEvent connEvent) => [deviceEvent, connEvent]
        ),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError || !snapshot.hasData) {
             return const Center(child: Text('Veri akışı hatası.'));
          }

          final events = snapshot.data as List<dynamic>;
          final deviceEvent = events[0] as DatabaseEvent;
          final connEvent = events[1] as DatabaseEvent;
          
          if (deviceEvent.snapshot.value == null) {
            return const Center(child: Text('Cihaz verisi bulunamadı.'));
          }

          final data = Map<String, dynamic>.from(deviceEvent.snapshot.value as Map);
          final isConnected = (connEvent.snapshot.value == true);

          // Force Offline Logic
          if (!isConnected) {
            data['is_online'] = false;
            data['durum'] = 'OFFLINE (Bağlantı Yok)';
          }

          final cihaz = Cihaz.fromMap(widget.cihazId, data);

          return SingleChildScrollView(
            controller: _scrollController,
            key: const PageStorageKey('detail_scroll'),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!cihaz.isOnline)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                    child: const Text('Cihaz Çevrimdışı (Offline). İşlem Yapılamaz.', style: TextStyle(color: Colors.red), textAlign: TextAlign.center),
                  ),
                _buildInfoCard(context, cihaz),
                const SizedBox(height: 24),
                
                // Disable UI if Offline
                Opacity(
                  opacity: cihaz.isOnline ? 1.0 : 0.5,
                  child: Column(
                    children: [
                      _buildGaugeGrid(context, cihaz),
                      const SizedBox(height: 24),
                      DeviceGraph(
                        title: 'Sıcaklık Değişimi (Son 1 Saat)',
                        color: Colors.redAccent,
                        dataPoints: [20, 22, 25, 24, 30, 35, 32, 28, 25, 22],
                      ),
                      const SizedBox(height: 24),
                      _buildCommandPanel(context, cihaz),
                    ],
                  ),
                )
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context, Cihaz cihaz) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _buildInfoItem(
              context, 
              Icons.power_settings_new_rounded, 
              'Bağlantı', 
              cihaz.isOnline ? 'Online' : 'Offline', 
              cihaz.isOnline ? Colors.green : Colors.grey
            ),
             _buildInfoItem(
              context, 
              Icons.toggle_on_rounded, 
              'Röle', 
              cihaz.durum, 
              (cihaz.durum == 'ACIK') ? Colors.green : ((cihaz.durum == 'HATA') ? Colors.red : Colors.grey)
            ),
            _buildInfoItem(
              context, 
              Icons.signal_cellular_alt_rounded, 
              'Sinyal', 
              '${cihaz.rssi} dBm', 
              _getSignalColor(cihaz.rssi)
            ),
            _buildInfoItem(
              context, 
              Icons.update_rounded, 
              'Son Veri', 
              '${cihaz.sonGuncelleme.hour}:${cihaz.sonGuncelleme.minute}:${cihaz.sonGuncelleme.second}', 
              Colors.orange
            ),
          ],
        ),
      ),
    );
  }

  Color _getSignalColor(int rssi) {
    if (rssi > -70) return Colors.green;
    if (rssi > -90) return Colors.orange;
    return Colors.red;
  }

  Widget _buildInfoItem(BuildContext context, IconData icon, String label, String value, Color color) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Icon(icon, size: 30, color: color),
        const SizedBox(height: 8),
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _buildGaugeGrid(BuildContext context, Cihaz cihaz) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 16,
      mainAxisSpacing: 16,
      children: [
        _buildGauge(context, 'Sıcaklık', cihaz.degerBirincil, '°C', Colors.redAccent, 0, 150),
        _buildGauge(context, 'Nem/Diğer', cihaz.degerIkincil, '%', Colors.cyan, 0, 100),
      ],
    );
  }

  Widget _buildGauge(BuildContext context, String title, double value, String unit, Color pointerColor, double min, double max) {
    final theme = Theme.of(context);
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            Expanded(
              child: SfRadialGauge(
                axes: <RadialAxis>[
                  RadialAxis(
                    minimum: min,
                    maximum: max,
                    showLabels: false,
                    showTicks: false,
                    axisLineStyle: const AxisLineStyle(
                      thickness: 0.2,
                      cornerStyle: CornerStyle.bothCurve,
                      thicknessUnit: GaugeSizeUnit.factor,
                    ),
                    pointers: <GaugePointer>[
                      RangePointer(
                        value: value,
                        width: 0.2,
                        cornerStyle: CornerStyle.bothCurve,
                        sizeUnit: GaugeSizeUnit.factor,
                        color: pointerColor,
                      ),
                    ],
                    annotations: <GaugeAnnotation>[
                      GaugeAnnotation(
                        widget: Text(
                          '$value $unit',
                          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        angle: 90,
                        positionFactor: 0.5,
                      )
                    ],
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommandPanel(BuildContext context, Cihaz cihaz) {
    final theme = Theme.of(context);
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Komut Gönder',
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            _buildActionButton(
              context, 
              cihaz,
              'Cihazı Başlat', 
              Icons.play_circle_fill_rounded, 
              Colors.green, 
              'BASLAT'
            ),
            const SizedBox(height: 8),
            _buildActionButton(
              context, 
              cihaz,
              'Cihazı Durdur', 
              Icons.stop_circle_rounded, 
              Colors.red, 
              'DURDUR'
            ),
            const SizedBox(height: 8),
            _buildActionButton(
              context, 
              cihaz,
              'Yeniden Başlat', 
              Icons.restart_alt_rounded, 
              theme.colorScheme.primary, 
              'RESET',
              isOutlined: true
            ),
            if (_lastCommandId != null)
              Padding(
                padding: const EdgeInsets.only(top: 16.0),
                child: StreamBuilder<DatabaseEvent>(
                  stream: _db.child('cihaz_komutlari/${widget.cihazId}/$_lastCommandId').onValue,
                  builder: (context, snapshot) {
                    if (!snapshot.hasData || snapshot.data!.snapshot.value == null) {
                      return const SizedBox();
                    }
                    final cmdData = Map<String, dynamic>.from(snapshot.data!.snapshot.value as Map);
                    final durum = cmdData['durum'];
                    
                    Color statusColor = Colors.grey;
                    if (durum == 'BEKLIYOR') statusColor = Colors.orange;
                    if (durum == 'ILETILDI') statusColor = Colors.blue;
                    if (durum == 'TAMAMLANDI') statusColor = Colors.green;
                    if (durum == 'BASARISIZ') statusColor = Colors.red;

                    return Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: statusColor),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (durum == 'BEKLIYOR') const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                          if (durum == 'BEKLIYOR') const SizedBox(width: 8),
                          Text('Son Komut: $durum', style: TextStyle(color: statusColor, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButton(BuildContext context, Cihaz cihaz, String label, IconData icon, Color color, String command, {bool isOutlined = false}) {
    final bool isPending = _pendingAction == command;
    final bool isEnabled = cihaz.isOnline && _pendingAction == null;

    return SizedBox(
      height: 50,
      child: ElevatedButton.icon(
        onPressed: isEnabled ? () => _sendCommand(cihaz, command, 1) : null,
        icon: isPending 
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Icon(icon),
        label: Text(isPending ? 'İletiliyor...' : label),
        style: ElevatedButton.styleFrom(
          backgroundColor: isOutlined ? Colors.transparent : color,
          foregroundColor: isOutlined ? color : Colors.white,
          side: isOutlined ? BorderSide(color: color, width: 2) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          disabledBackgroundColor: Colors.grey.shade300,
          disabledForegroundColor: Colors.grey.shade500,
        ),
      ),
    );
  }

  Future<void> _sendCommand(Cihaz cihaz, String command, int val) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Komut göndermek için giriş yapmalısınız.')));
      return;
    }

    // Generate Command ID
    final newCmdRef = _db.child('cihaz_komutlari').child(widget.cihazId).push();
    if (mounted) {
      setState(() {
        _lastCommandId = newCmdRef.key;
        _pendingAction = command; // UI Feedback State
        _pendingValue = (command == 'BASLAT') ? 1 : ((command == 'DURDUR') ? 0 : null);
        _commandSentTime = DateTime.now();
      });
      
      // Monitor Command Status for Completion (Fix for Reset)
      final cmdId = newCmdRef.key!;
      late StreamSubscription cmdSub;
      cmdSub = newCmdRef.child('durum').onValue.listen((event) {
        if (!mounted) { cmdSub.cancel(); return; }
        final status = event.snapshot.value as String?;
        if (status == 'TAMAMLANDI' || status == 'BASARISIZ') {
           // Completion Detected
           cmdSub.cancel();
           
           if (_pendingAction == command) { // Ensure it's the same action
             setState(() { _pendingAction = null; _pendingValue = null; });
             final isSuccess = status == 'TAMAMLANDI';
             
             ScaffoldMessenger.of(context).showSnackBar(
               SnackBar(
                 content: Row(children: [
                   Icon(isSuccess ? Icons.check_circle : Icons.error, color: Colors.white),
                   const SizedBox(width: 8),
                   Text('$command İşlemi ${isSuccess ? 'Başarılı' : 'Başarısız'}!'),
                 ]),
                 backgroundColor: isSuccess ? Colors.green : Colors.red,
                 duration: const Duration(seconds: 3),
               )
             );
           }
        }
      });
    }

    // Protocol Logic
    String cmdType = 'set';
    int payloadVal = 0;

    if (command == 'BASLAT') {
      cmdType = 'set';
      payloadVal = 1;
    } else if (command == 'DURDUR') {
      cmdType = 'set';
      payloadVal = 0;
    } else if (command == 'RESET') {
      cmdType = 'reset';
      payloadVal = 0;
    }

    // Write to Firebase (Persistence)
    await newCmdRef.set({
      'komut_id': newCmdRef.key,
      'aksiyon': command,
      'gonderen_uid': userId,
      'timestamp': ServerValue.timestamp,
      'durum': 'BEKLIYOR',
      'target_node': cihaz.nodeId,
      'channel': cihaz.pin, 
      'cmd': cmdType,
      'val': payloadVal,
    });
    
    // Send DIRECT Command via MQTT (Speed)
    final mqttPayload = {
      'komut_id': newCmdRef.key,
      'device_key': widget.cihazId, // Required for Bridge to update DB
      'aksiyon': command,
      'gonderen_uid': userId,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'durum': 'BEKLIYOR',
      'target_node': cihaz.nodeId,
      'channel': cihaz.pin,
      'cmd': cmdType,
      'val': payloadVal,
    };
    
    MqttService.instance.publish('inn/cmd', mqttPayload);
  }
}
