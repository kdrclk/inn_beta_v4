
import 'package:firebase_database/firebase_database.dart';

class DatabaseSeeder {
  final DatabaseReference _db = FirebaseDatabase.instance.ref();

  Future<void> seedDatabase() async {
    // 1. Cihazlar (cihazlar_anlik)
    final Map<String, dynamic> cihazlar = {
      "cihaz_001": {
        "ad": "Fırın Sıcaklık Sensörü",
        "tip": "SICAKLIK",
        "lokasyon": "Hat-3",
        "is_online": true,
        "deger_birincil": 150.5,
        "deger_ikincil": 45.0,
        "rssi": -85,
        "son_guncelleme": DateTime.now().millisecondsSinceEpoch
      },
      "cihaz_002": {
        "ad": "Ana Su Deposu",
        "tip": "BASINC",
        "lokasyon": "Depo-A",
        "is_online": true,
        "deger_birincil": 3.4,
        "deger_ikincil": 60.2,
        "rssi": -72,
        "son_guncelleme": DateTime.now().millisecondsSinceEpoch
      },
      "cihaz_003": {
        "ad": "Jeneratör Yakıt",
        "tip": "SEVIYE",
        "lokasyon": "Dis-Saha",
        "is_online": false,
        "deger_birincil": 20.0,
        "deger_ikincil": 0.0,
        "rssi": -95,
        "son_guncelleme": DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch
      }
    };

    await _db.child('cihazlar_anlik').set(cihazlar);

    // 2. Sistem Logları (sistem_loglari)
    // Önce temizle
    await _db.child('sistem_loglari').remove();
    
    // Yeni loglar ekle
    final logRef = _db.child('sistem_loglari');
    
    await logRef.push().set({
      "mesaj": "Sistem başlatıldı.",
      "timestamp": DateTime.now().subtract(const Duration(minutes: 30)).millisecondsSinceEpoch,
      "seviye": "BILGI",
      "kaynak": "Sistem",
      "okundu": true
    });

    await logRef.push().set({
      "mesaj": "cihaz_003 bağlantısı koptu.",
      "timestamp": DateTime.now().subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
      "seviye": "UYARI",
      "kaynak": "cihaz_003",
      "okundu": false
    });
    
    await logRef.push().set({
      "mesaj": "Fırın sıcaklığı normal değerlerde.",
      "timestamp": DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
      "seviye": "BILGI",
      "kaynak": "cihaz_001",
      "okundu": true
    });

    // 3. Komutlar (Temizle)
    await _db.child('cihaz_komutlari').remove();
  }
}
