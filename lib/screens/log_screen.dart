
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/models/sistem_log_model.dart';
import 'package:myapp/services/firebase_service.dart';

class LogScreen extends StatefulWidget {
  const LogScreen({super.key});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  final FirebaseService _firebaseService = FirebaseService();
  bool _onlyErrors = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : Colors.grey[100],
      appBar: AppBar(
        title: const Text('Sistem Logları'),
        actions: [
          FilterChip(
            label: const Text('Sadece Hatalar'),
            selected: _onlyErrors,
            onSelected: (val) {
              setState(() {
                _onlyErrors = val;
              });
            },
            backgroundColor: Colors.transparent,
            selectedColor: Colors.red.withValues(alpha: 0.2),
            checkmarkColor: Colors.red,
            side: BorderSide(
              color: _onlyErrors ? Colors.red : Colors.grey,
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: StreamBuilder<List<SistemLog>>(
        stream: _firebaseService.loglarStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(child: Text('Hata: ${snapshot.error}'));
          }

          if (!snapshot.hasData || snapshot.data!.isEmpty) {
            return const Center(child: Text('Henüz log kaydı yok.'));
          }

          var logs = snapshot.data!;

          if (_onlyErrors) {
            logs = logs.where((log) => log.seviye == LogSeviyesi.HATA).toList();
          }

          return ListView.builder(
            itemCount: logs.length,
            padding: const EdgeInsets.all(8),
            itemBuilder: (context, index) {
              final log = logs[index];
              return Card(
                color: isDark ? Colors.black54 : Colors.white,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: log.renk.withValues(alpha: 0.5), width: 1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(log.ikon, color: log.renk, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  log.kaynak,
                                  style: TextStyle(
                                    color: log.renk,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'RobotoMono', // Monospace font for terminal look
                                  ),
                                ),
                                Text(
                                  DateFormat('HH:mm:ss').format(log.zaman),
                                  style: TextStyle(
                                    color: Colors.grey,
                                    fontSize: 12,
                                    fontFamily: 'RobotoMono',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              log.mesaj,
                              style: TextStyle(
                                color: isDark ? Colors.white70 : Colors.black87,
                                fontFamily: 'RobotoMono',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
