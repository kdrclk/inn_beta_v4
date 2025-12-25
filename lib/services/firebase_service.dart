import 'package:firebase_database/firebase_database.dart';
import 'package:myapp/models/sistem_log_model.dart';
import 'package:myapp/models/cihaz_model.dart';
import 'package:myapp/models/node_model.dart';
import 'package:myapp/services/mqtt_service.dart'; // IMPORT ADDED

import 'package:rxdart/rxdart.dart';

class FirebaseService {
  final DatabaseReference _db = FirebaseDatabase.instance.ref();

  // App Connection Stream
  Stream<bool> get connectionStream => _db.child('.info/connected').onValue.map((event) {
    return event.snapshot.value == true;
  });

  // Cihazları dinle (Offline Mode Destekli)
  Stream<List<Cihaz>> get cihazlarStream {

    return Rx.combineLatest2(
      _db.child('cihazlar_anlik').onValue,
      connectionStream,
      (DatabaseEvent deviceEvent, bool isConnected) {
        final data = deviceEvent.snapshot.value;
        if (data == null) return <Cihaz>[];
        
        final Map<dynamic, dynamic> map = data as Map<dynamic, dynamic>;
        
        return map.entries.map((e) {
          final rawMap = Map<String, dynamic>.from(e.value as Map);
          
          // Force Offline if App is disconnected
          if (!isConnected) {
            rawMap['is_online'] = false;
            rawMap['durum'] = 'OFFLINE (Baglanti Yok)';
          }
          
          return Cihaz.fromMap(e.key, rawMap);
        }).toList();
      }
    );
  }

  // NEW: Node Management Stream
  Stream<List<SystemNode>> get nodesStream => _db.child('sistem_nodelari').onValue.map((event) {
    final List<SystemNode> nodes = [];
    if (event.snapshot.value != null) {
      final map = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
      map.forEach((key, value) {
        nodes.add(SystemNode.fromMap(key, Map<String, dynamic>.from(value)));
      });
    }
    return nodes;
  });

  // NEW: Add Node
  Future<void> addNode(SystemNode node) async {
      await _db.child('sistem_nodelari/${node.id}').set(node.toMap());
  }

  // NEW: Delete Node
  Future<void> deleteNode(String nodeId) async {
      await _db.child('sistem_nodelari/$nodeId').remove();
  }


  // Logları dinle
  Stream<List<SistemLog>> get loglarStream {
    return _db.child('sistem_loglari').orderByChild('timestamp').limitToLast(100).onValue.map((event) {
      final data = event.snapshot.value;
      if (data == null) return [];

      final Map<dynamic, dynamic> map = data as Map<dynamic, dynamic>;
      final List<SistemLog> logs = map.entries.map((e) => SistemLog.fromMap(e.key, Map<dynamic, dynamic>.from(e.value))).toList();
      
      // Tarihe göre tersten sırala (en yeni en üstte)
      logs.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return logs;
    });
  }

  // Komut gönder (MQTT Direct)
  Future<void> komutGonder(String cihazId, String komut, String userId) async {
    // Ensure MQTT Connected
    await MqttService.instance.connect();
    
    // Construct Command Payload for Bridge
    final payload = {
       "device_key": cihazId,
       "aksiyon": komut,
       "timestamp": DateTime.now().millisecondsSinceEpoch,
       "komut_id": "app_${DateTime.now().millisecondsSinceEpoch}" // Fix: key must be 'komut_id'
    };
    
    MqttService.instance.publish('inn/cmd', payload);
    print('Command sent via MQTT: $payload');
  }

  // Cihaz Sil (Node'dan ve DB'den)
  Future<void> deleteDevice(Cihaz device) async {
    if (device.nodeId.isNotEmpty) {
      await MqttService.instance.connect();
      
      String targetNode = device.parentNodeId.isNotEmpty ? device.parentNodeId : device.nodeId;
      
      final payload = {
        'cmd': 'config',
        'komut_id': 'app_del_${DateTime.now().millisecondsSinceEpoch}',
        'target_node': targetNode,
        'channel': device.configChannel,
        'type': 0, // DELETE
        'timestamp': DateTime.now().millisecondsSinceEpoch
      };
      
      MqttService.instance.publish('inn/cmd', payload);
    }
    
    // 2. DB'den Sil
    await _db.child('cihazlar_anlik').child(device.id).remove();
  }

  // NEW: Toggle Repeating Test Mode (Broadcast)
  Future<void> toggleRepeatingMode(bool enable) async {
      await MqttService.instance.connect();
      
      final snapshot = await _db.child('cihazlar_anlik').get();
      if (!snapshot.exists) return;
      final data = snapshot.value as Map<dynamic, dynamic>;
      final Set<String> targetNodes = {};

      data.forEach((key, value) {
         String devId = key.toString();
         if (devId.startsWith('cihaz_')) {
             final parts = devId.split('_');
             if (parts.length >= 2) targetNodes.add(parts[1]);
         }
      });

      for (String nodeId in targetNodes) {
          final payload = {
            'cmd': 'sys_config', 
            'komut_id': 'app_loop_${DateTime.now().millisecondsSinceEpoch}_$nodeId',
            'target_node': nodeId,
            'val': enable ? 1 : 0,
            'timestamp': DateTime.now().millisecondsSinceEpoch
          };
          MqttService.instance.publish('inn/cmd', payload);
      }
  }

  // --- Helpers for Sequential Test UI ---
  Future<List<Cihaz>> getDevicesOnce() async {
    final snapshot = await _db.child('cihazlar_anlik').get();
    if (!snapshot.exists) return [];
    
    final data = snapshot.value as Map<dynamic, dynamic>;
    return data.entries.map((e) {
        final rawMap = Map<String, dynamic>.from(e.value as Map);
        return Cihaz.fromMap(e.key, rawMap);
    }).toList();
  }

  Future<Cihaz?> getDeviceByNodeId(String nodeId) async {
    final all = await getDevicesOnce();
    try {
      return all.firstWhere((d) => d.nodeId == nodeId);
    } catch (e) {
      return null;
    }
  }

  Future<void> sendTestModeCommand(String nodeId, bool enable) async {
    await MqttService.instance.connect();
    final payload = {
            'cmd': 'sys_config', 
            'sub': 0, // 0=Repeating Mode
            'komut_id': 'app_seq_${DateTime.now().millisecondsSinceEpoch}',
            'target_node': nodeId,
            'val': enable ? 1 : 0,
            'timestamp': DateTime.now().millisecondsSinceEpoch
    };
    MqttService.instance.publish('inn/cmd', payload);
  }

  Future<void> sendHopsCommand(String nodeId, int hops) async {
    await MqttService.instance.connect();
    final payload = {
            'cmd': 'sys_config',
            'sub': 1, // 1=Set Hops
            'komut_id': 'app_hops_${DateTime.now().millisecondsSinceEpoch}',
            'target_node': nodeId,
            'val': hops,
            'timestamp': DateTime.now().millisecondsSinceEpoch
    };
    MqttService.instance.publish('inn/cmd', payload);
    print('[APP] Sent Hops Command: Node=$nodeId Hops=$hops');
  }
}
