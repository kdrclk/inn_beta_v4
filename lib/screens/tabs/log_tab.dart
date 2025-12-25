
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/models/sistem_log_model.dart';
import 'package:myapp/services/firebase_service.dart';
import 'package:myapp/screens/terminal_screen.dart';

class LogTab extends StatefulWidget {
  const LogTab({super.key});

  @override
  State<LogTab> createState() => _LogTabState();
}

class _LogTabState extends State<LogTab> {
  final FirebaseService _firebaseService = FirebaseService();
  bool _onlyErrors = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Canlı Sistem Logları',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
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
                IconButton(
                  icon: const Icon(Icons.terminal, color: Colors.green),
                  tooltip: 'Canlı Terminal',
                  onPressed: () {
                    // Lazy import workaround or just ensure imports are top-level
                    // Assuming TerminalScreen is imported.
                    Navigator.push(context, MaterialPageRoute(builder: (c) => const TerminalScreen()));
                  },
                ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<List<SistemLog>>(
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
                    color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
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
                                        fontFamily: 'RobotoMono',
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
        ),
      ],
    );
  }
}
