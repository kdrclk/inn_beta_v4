import 'dart:async';
import 'package:flutter/material.dart';

import 'package:myapp/models/cihaz_model.dart';
import 'package:myapp/services/firebase_service.dart';
import 'package:myapp/widgets/cihaz_kart.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final FirebaseService _firebaseService = FirebaseService();
  final ScrollController _scrollController = ScrollController();


  
  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return StreamBuilder<List<Cihaz>>(
      stream: _firebaseService.cihazlarStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(child: Text('Hata: ${snapshot.error}'));
        }

        final cihazlar = snapshot.data ?? [];

        if (cihazlar.isEmpty) {
          return const Center(child: Text('Kayıtlı cihaz bulunamadı.'));
        }

        // Özet Bilgiler
        final totalDevices = cihazlar.length;
        final onlineDevices = cihazlar.where((c) => c.isOnline).length;
        final offlineDevices = totalDevices - onlineDevices;

        // Bildirim Kontrolü (Basit bir örnek: Offline cihaz varsa veya sıcaklık > 100 ise)
        // Not: Bu kontrol her veri geldiğinde çalışır. Gerçek uygulamada debounce veya state kontrolü gerekir.
        // Şimdilik sadece örnek olarak ekliyoruz.
        for (var cihaz in cihazlar) {
          if (cihaz.degerBirincil > 100) {
             // Sıcaklık yüksek uyarısı (Sürekli bildirim atmaması için kontrol eklenebilir)
             // NotificationService().showNotification(id: 1, title: 'Yüksek Sıcaklık!', body: '${cihaz.ad} sıcaklığı kritik seviyede: ${cihaz.degerBirincil}');
          }
        }

        return Column(
          children: [
            // Özet Header
            Container(
              padding: const EdgeInsets.all(16),
              color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildSummaryItem(context, 'Toplam', totalDevices.toString(), Colors.blue),
                  _buildSummaryItem(context, 'Online', onlineDevices.toString(), Colors.green),
                  _buildSummaryItem(context, 'Offline', offlineDevices.toString(), Colors.red),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                itemCount: cihazlar.length,
                itemBuilder: (context, index) {
                  return CihazKart(
                    key: ValueKey(cihazlar[index].id),
                    cihaz: cihazlar[index]
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSummaryItem(BuildContext context, String label, String value, Color color) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          value,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
