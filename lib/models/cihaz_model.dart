
class Cihaz {
  final String id;
  final String ad;
  final String tip;
  final String lokasyon;
  final double degerBirincil;
  final double degerIkincil;
  final int rssi;
  final int sonGuncellemeTimestamp;
  final String durum;
  final bool dbIsOnline; // New field from DB
  final bool testMode; // 0xF3 ACK Status
  
  // Configuration Fields (Phase 9)
  final String parentNodeId;
  final int pin;
  final int configChannel;
  final int sensorType;
  final int configInterval;
  final int hops; // Dynamic Hops

  Cihaz({
    required this.id,
    required this.ad,
    required this.tip,
    required this.lokasyon,
    required this.degerBirincil,
    required this.degerIkincil,
    required this.rssi,
    required this.sonGuncellemeTimestamp,
    required this.durum,
    required this.dbIsOnline,
    required this.testMode,
    required this.parentNodeId,
    required this.pin,
    required this.configChannel,
    required this.sensorType,
    required this.configInterval,
    required this.hops,
  });

  bool get isOnline {
    // 1. If DB says Offline, believe it immediately!
    if (!dbIsOnline) return false;

    // 2. Fallback: If DB says Online but time expired (Watchdog slow?), mark offline locally
    final now = DateTime.now().millisecondsSinceEpoch;
    // Considered Online if seen within last 70 seconds
    return (now - sonGuncellemeTimestamp) < (70 * 1000); 
  }

  DateTime get sonGuncelleme => DateTime.fromMillisecondsSinceEpoch(sonGuncellemeTimestamp);

  // Parse "cihaz_D3723DA2_01" -> Node: D3723DA2, Channel: 1
  String get nodeId {
    if (id.startsWith('cihaz_')) {
      final parts = id.split('_');
      if (parts.length >= 3) return parts[1];
    }
    return id; // Fallback
  }

  int get channelId {
    if (id.startsWith('cihaz_')) {
      final parts = id.split('_');
      if (parts.length >= 3) return int.tryParse(parts[2]) ?? 0;
    }
    return 0; // Default
  }

  factory Cihaz.fromMap(String id, Map<dynamic, dynamic> data) {
    // Basic Parsing (handle dynamic types safely)
    final updated = (data['son_guncelleme'] ?? 0).toInt();

    // Parse ID for fallback defaults
    String defaultNodeId = '';
    int defaultChannel = 0;
    if (id.startsWith('cihaz_')) {
      final parts = id.split('_');
      if (parts.length >= 3) {
        defaultNodeId = parts[1];
        defaultChannel = int.tryParse(parts[2]) ?? 0;
      }
    }

    return Cihaz(
      id: id,
      ad: data['ad'] ?? id,
      tip: data['tip'] ?? 'SENS_GENERIC',
      lokasyon: data['lokasyon'] ?? 'Bilinmiyor',
      degerBirincil: (data['deger_birincil'] ?? 0).toDouble(),
      degerIkincil: (data['deger_ikincil'] ?? 0).toDouble(),
      rssi: (data['rssi'] ?? 0).toInt(),
      sonGuncellemeTimestamp: updated,
      durum: data['durum'] ?? 'BILINMIYOR',
      dbIsOnline: data['is_online'] ?? true, // Default to True
      testMode: data['test_mode'] ?? false, // Default False
      
      // Configuration Defaults (Read from DB or fallback)
      parentNodeId: data['parent_node'] ?? defaultNodeId,
      pin: (data['pin'] ?? -1).toInt(),
      configChannel: (data['channel'] ?? defaultChannel).toInt(),
      sensorType: (data['sensor_type'] ?? 0).toInt(),
      configInterval: (data['interval'] ?? 10).toInt(),
      hops: (data['hops'] ?? 5).toInt(), // Default 5
    );
  }
}
