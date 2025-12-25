
// ignore_for_file: constant_identifier_names

import 'package:flutter/material.dart';

enum LogSeviyesi {
  BILGI,
  UYARI,
  HATA,
  KOMUT_GIDEN,
  KOMUT_ACK,
  UNKNOWN
}

class SistemLog {
  final String id;
  final String mesaj;
  final int timestamp;
  final LogSeviyesi seviye;
  final String kaynak;
  final bool okundu;

  SistemLog({
    required this.id,
    required this.mesaj,
    required this.timestamp,
    required this.seviye,
    required this.kaynak,
    this.okundu = false,
  });

  DateTime get zaman => DateTime.fromMillisecondsSinceEpoch(timestamp);

  // Log seviyesine göre renk döndüren yardımcı metot
  Color get renk {
    switch (seviye) {
      case LogSeviyesi.BILGI:
        return Colors.blue.shade300;
      case LogSeviyesi.UYARI:
        return Colors.yellow.shade400;
      case LogSeviyesi.HATA:
        return Colors.red.shade400;
      case LogSeviyesi.KOMUT_GIDEN:
        return Colors.purple.shade300;
      case LogSeviyesi.KOMUT_ACK:
        return Colors.green.shade400;
      default:
        return Colors.grey;
    }
  }

    // Log seviyesine göre ikon döndüren yardımcı metot
  IconData get ikon {
    switch (seviye) {
      case LogSeviyesi.BILGI:
        return Icons.info_outline_rounded;
      case LogSeviyesi.UYARI:
        return Icons.warning_amber_rounded;
      case LogSeviyesi.HATA:
        return Icons.error_outline_rounded;
      case LogSeviyesi.KOMUT_GIDEN:
        return Icons.send_rounded;
      case LogSeviyesi.KOMUT_ACK:
        return Icons.check_circle_outline_rounded;
      default:
        return Icons.help_outline_rounded;
    }
  }


  factory SistemLog.fromMap(String id, Map<dynamic, dynamic> map) {
    return SistemLog(
      id: id,
      mesaj: map['mesaj'] ?? 'Mesaj yok',
      timestamp: map['timestamp'] ?? 0,
      kaynak: map['kaynak'] ?? 'Bilinmiyor',
      seviye: _parseLogSeviyesi(map['seviye'] ?? 'BILGI'),
      okundu: map['okundu'] ?? false,
    );
  }

  static LogSeviyesi _parseLogSeviyesi(String seviyeStr) {
    try {
      return LogSeviyesi.values.firstWhere(
        (e) => e.name == seviyeStr,
        orElse: () => LogSeviyesi.UNKNOWN,
      );
    } catch (e) {
      return LogSeviyesi.UNKNOWN;
    }
  }
}
