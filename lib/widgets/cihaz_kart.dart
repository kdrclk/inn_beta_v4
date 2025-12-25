
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:myapp/models/cihaz_model.dart';
import 'package:myapp/screens/cihaz_detay_screen.dart';
import 'package:myapp/screens/device_config_screen.dart';

class CihazKart extends StatefulWidget {
  final Cihaz cihaz;

  const CihazKart({super.key, required this.cihaz});

  @override
  State<CihazKart> createState() => _CihazKartState();
}

class _CihazKartState extends State<CihazKart> {
  Timer? _offlineCheckerTimer;

  @override
  void initState() {
    super.initState();
    // Refresh THIS card every 5 seconds to update "Online/Offline" status
    // independent of the main list stream.
    _offlineCheckerTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _offlineCheckerTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // This getter checks (now - lastSeen) dynamically on every build
    final bool isOnline = widget.cihaz.isOnline; 

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => CihazDetayScreen(cihazId: widget.cihaz.id),
          ),
        );
      },
      child: Card(
        shadowColor: (isOnline ? theme.colorScheme.tertiary : theme.colorScheme.error).withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15.0),
          side: BorderSide(
            color: isOnline ? theme.colorScheme.tertiary.withValues(alpha: 0.7) : theme.colorScheme.error.withValues(alpha: 0.7),
            width: 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildKartBaslik(theme, widget.cihaz.ad, isOnline),
              const SizedBox(height: 16),
              Divider(color: theme.dividerColor, thickness: 0.8),
              const SizedBox(height: 12),
              _buildSensorGostergeleri(theme, widget.cihaz),
              const SizedBox(height: 16),
              // Mini Status Icons
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildMiniIcon(theme, Icons.wifi, isOnline ? Colors.green : Colors.grey, isOnline ? 'Online' : 'Off'),
                     _buildMiniIcon(
                      theme, 
                      Icons.toggle_on, 
                      (widget.cihaz.durum == 'ACIK') ? Colors.green : ((widget.cihaz.durum == 'HATA') ? Colors.red : Colors.grey),
                      widget.cihaz.durum
                    ),
                    _buildMiniIcon(theme, Icons.signal_cellular_alt, _getSignalColor(widget.cihaz.rssi), '${widget.cihaz.rssi}dB'),
                    _buildMiniIcon(theme, Icons.access_time, Colors.orange, '${widget.cihaz.sonGuncelleme.hour}:${widget.cihaz.sonGuncelleme.minute}'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKartBaslik(ThemeData theme, String cihazAd, bool isOnline) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            cihazAd,
            style: theme.textTheme.headlineSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Row(
          children: [
            Icon(
              Icons.circle,
              color: isOnline ? Colors.greenAccent : theme.colorScheme.error,
              size: 14,
            ),
            const SizedBox(width: 6),
            Text(
              isOnline ? 'ONLINE' : 'OFFLINE',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isOnline ? Colors.greenAccent : theme.colorScheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        IconButton(
          icon: const Icon(Icons.settings, size: 20),
          color: theme.colorScheme.onSurfaceVariant,
          tooltip: 'Ayarlar',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => DeviceConfigScreen(device: widget.cihaz),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildSensorGostergeleri(ThemeData theme, Cihaz cihaz) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _buildSensorGosterge(
          icon: Icons.thermostat,
          deger: cihaz.degerBirincil.toStringAsFixed(1),
          label: 'Değer 1',
          theme: theme,
          color: theme.colorScheme.primary,
        ),
        _buildSensorGosterge(
          icon: Icons.water_drop_outlined,
          deger: cihaz.degerIkincil.toStringAsFixed(1),
          label: 'Değer 2',
          theme: theme,
          color: theme.colorScheme.secondary,
        ),
      ],
    );
  }

  Widget _buildSensorGosterge({
    required IconData icon,
    required String deger,
    required String label,
    required ThemeData theme,
    required Color color,
  }) {
    return Column(
      children: [
        Icon(icon, size: 28, color: color),
        const SizedBox(height: 4),
        Text(deger, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
  }

  Color _getSignalColor(int rssi) {
    if (rssi > -70) return Colors.green;
    if (rssi > -90) return Colors.orange;
    return Colors.red;
  }

  Widget _buildMiniIcon(ThemeData theme, IconData icon, Color color, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Text(text, style: theme.textTheme.bodySmall?.copyWith(fontSize: 10, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
