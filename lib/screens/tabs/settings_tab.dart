
import 'package:flutter/material.dart';
import 'package:myapp/providers/theme_provider.dart';
import 'package:myapp/screens/profile_screen.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/models/cihaz_model.dart'; // IMPORT ADDED
import 'package:myapp/services/firebase_service.dart';
import 'package:myapp/services/database_seeder.dart';
import 'package:myapp/services/mqtt_service.dart';
import 'package:provider/provider.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  bool _notificationsEnabled = true;

  // We don't need local state for Repeating Mode anymore, we check the Stream
  // But for the 'Switch' value, we can use a heuristic.

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: ListView(
        padding: const EdgeInsets.all(20.0),
        children: [
          _buildSectionTitle(context, 'Görünüm Ayarları'),
          const SizedBox(height: 10),
          _buildThemeSwitch(context, themeProvider),
          const Divider(height: 40, thickness: 1),
          
          _buildSectionTitle(context, 'Bildirimler'),
          const SizedBox(height: 10),
          _buildNotificationSwitch(context),
          const Divider(height: 40, thickness: 1),

          _buildSectionTitle(context, 'Uygulama Bilgileri'),
          const SizedBox(height: 10),
          _buildInfoTile(context, 'Versiyon', '1.1.0'),
          _buildInfoTile(context, 'Geliştirici', 'Gemini AI'),
          const Divider(height: 40, thickness: 1),
          
          _buildSectionTitle(context, 'Hesap'),
          const SizedBox(height: 10),
          _buildActionTile(context, 'Profilim', Icons.person_outline_rounded, () {
            Navigator.push(context, MaterialPageRoute(builder: (context) => const ProfileScreen()));
          }),
          _buildActionTile(context, 'Çıkış Yap', Icons.logout_rounded, () async {
            await AuthService().signOut();
            // Main.dart stream'i sayesinde otomatik olarak Login ekranına dönecektir.
          }, color: Colors.red),
          
          const Divider(height: 40, thickness: 1),
          _buildSectionTitle(context, 'Geliştirici Araçları'),
          const SizedBox(height: 10),
          _buildActionTile(context, 'Veritabanını Onar/Sıfırla', Icons.build_circle_outlined, () async {
             showDialog(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Veritabanı Sıfırlama'),
                content: const Text('Tüm veritabanı silinecek ve varsayılan verilerle (blueprint\'e uygun) tekrar oluşturulacak. Emin misiniz?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('İptal')),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Veritabanı sıfırlanıyor...')));
                      try {
                        await DatabaseSeeder().seedDatabase();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Veritabanı başarıyla güncellendi!'), backgroundColor: Colors.green));
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Hata: $e'), backgroundColor: Colors.red));
                        }
                      }
                    },
                    child: const Text('Sıfırla', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            );
          }, color: Colors.orange),
          
          
          _buildActionTile(context, 'Hop / Menzil Yönetimi', Icons.alt_route_rounded, () {
              _showHopsManager(context);
          }, color: Colors.purple),

          _buildActionTile(context, 'Repeating Test Modu', Icons.network_check, () {
             showDialog(
               context: context,
               builder: (ctx) => StreamBuilder<List<Cihaz>>(
                 stream: FirebaseService().cihazlarStream,
                 builder: (context, snapshot) {
                   final devices = snapshot.data ?? [];
                   
                   // Re-use logic to get consistent Total vs Verified
                   final Map<String, bool> nodeStatus = {};
                   for(var d in devices) {
                       bool current = nodeStatus[d.nodeId] ?? false;
                       nodeStatus[d.nodeId] = current || d.testMode;
                   }
                   
                   final totalNodes = nodeStatus.length;
                   final verifiedCount = nodeStatus.values.where((v) => v).length;
                   
                   // Determine if 'All Active'
                   bool allActive = totalNodes > 0 && verifiedCount >= totalNodes;

                   return AlertDialog(
                     title: const Text('Repeating Test Modu'),
                     content: Column(
                       mainAxisSize: MainAxisSize.min,
                       children: [
                         const Text('Bu mod açıldığında, cihazlar sadece dolaylı (repeater) mesajları kabul eder.'),
                         const SizedBox(height: 20),
                         
                         // Status Indicator
                         Container(
                           padding: const EdgeInsets.all(12),
                           decoration: BoxDecoration(
                             color: allActive ? Colors.green.withOpacity(0.1) : Colors.orange.withOpacity(0.1),
                             borderRadius: BorderRadius.circular(8),
                             border: Border.all(color: allActive ? Colors.green : Colors.orange),
                           ),
                           child: Row(
                             children: [
                               Icon(allActive ? Icons.check_circle : Icons.sync, color: allActive ? Colors.green : Colors.orange),
                               const SizedBox(width: 12),
                               Expanded(
                                 child: Text(
                                   allActive ? "Mod Aktif (Tüm Cihazlar)" : "Doğrulanıyor: $verifiedCount / $totalNodes",
                                   style: TextStyle(fontWeight: FontWeight.bold, color: allActive ? Colors.green : Colors.orange),
                                 ),
                               ),
                             ],
                           ),
                         ),
                         const SizedBox(height: 20),

                         // Status & Progress UI
                         StatefulBuilder(
                           builder: (context, setInnerState) {
                             return Column(
                               mainAxisSize: MainAxisSize.min,
                               children: [
                                 Text(_statusMessage, textAlign: TextAlign.center),
                                 if (_isTesting) ...[
                                   const SizedBox(height: 20),
                                   LinearProgressIndicator(value: _progress),
                                 ],
                                 const SizedBox(height: 20),
                                 
                                 if (!_isTesting)
                                   SwitchListTile(
                                     title: Text(allActive ? 'Mod Açık' : 'Mod Kapalı'),
                                     subtitle: const Text('Testi başlatmak için değiştirin'),
                                     value: allActive,
                                     activeColor: Colors.green,
                                     onChanged: (val) => _runSequentialTest(context, setInnerState, val),
                                   )
                               ],
                             );
                           }
                         )
                       ],
                     ),
                     actions: [
                        if (!_isTesting)
                        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat'))
                     ]
                   );
                 }
               )
             );
          }, color: Colors.blue),
        ],
      ),
    );
  }

  // Sequential Test Logic
  bool _isTesting = false;
  String _statusMessage = "İşlem seçiniz.";
  double _progress = 0.0;

  Future<void> _runSequentialTest(BuildContext context, StateSetter setInnerState, bool enable) async {
      setInnerState(() {
        _isTesting = true;
        _progress = 0.0;
        _statusMessage = "Cihaz listesi alınıyor...";
      });

      try {
        // 1. Get Devices
        final devices = await FirebaseService().getDevicesOnce();
        final uniqueNodes = <String>{};
        final nodeList = <Cihaz>[];
        
        for(var d in devices) {
          if (!uniqueNodes.contains(d.nodeId)) {
            uniqueNodes.add(d.nodeId);
            nodeList.add(d);
          }
        }

        if (nodeList.isEmpty) {
           setInnerState(() => _statusMessage = "Hiç cihaz bulunamadı.");
           _isTesting = false;
           return;
        }

        int completed = 0;
        int total = nodeList.length;

        // 2. Iterate Sequentially
        for (var node in nodeList) {
           setInnerState(() {
             _statusMessage = "${completed + 1}/$total: ${node.ad} (${node.nodeId}) ${enable ? 'açılıyor' : 'kapatılıyor'}...";
             _progress = completed / total;
           });

           // Send Command via MQTT
           await FirebaseService().sendTestModeCommand(node.nodeId, enable);

           // Wait for ACK (Timeout 5s)
           bool success = await _waitForNodeAck(node.nodeId, enable);
           
           if (!success) {
              setInnerState(() {
                _statusMessage = "HATA: ${node.ad} yanıt vermedi! İşlem durduruldu.";
                _isTesting = false;
              });
              return; // Stop on error
           }

           completed++;
        }

        setInnerState(() {
          _statusMessage = "BAŞARILI! Tüm cihazlar (${completed}/${total}) doğrulandı.";
          _progress = 1.0;
          _isTesting = false;
        });

      } catch (e) {
         setInnerState(() {
           _statusMessage = "Sistem Hatası: $e";
           _isTesting = false;
         });
      }
  }

  Future<bool> _waitForNodeAck(String nodeId, bool targetState) async {
    // Poll DB for 5-8 seconds to see if 'testMode' matches targetState
    int maxRetries = 40; // 40 * 200ms = 8 seconds
    while (maxRetries > 0) {
       await Future.delayed(const Duration(milliseconds: 200));
       var updatedDev = await FirebaseService().getDeviceByNodeId(nodeId);
       if (updatedDev != null && updatedDev.testMode == targetState) {
         return true;
       }
       maxRetries--;
    }
    return false;
  }


  Widget _buildSectionTitle(BuildContext context, String title) {
    return Text(
      title,
      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.bold,
          ),
    );
  }

  Widget _buildThemeSwitch(BuildContext context, ThemeProvider themeProvider) {
    final theme = Theme.of(context);
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SwitchListTile(
        title: Text('Koyu Mod', style: theme.textTheme.bodyLarge),
        subtitle: Text(
          themeProvider.isDarkMode ? 'Karanlığın gücü seninle olsun' : 'Aydınlık tarafa geç',
          style: theme.textTheme.bodyMedium,
        ),
        value: themeProvider.isDarkMode,
        onChanged: (value) {
          themeProvider.toggleTheme(value);
        },
        activeThumbColor: theme.colorScheme.primary,
        secondary: Icon(
          themeProvider.isDarkMode ? Icons.nightlight_round : Icons.wb_sunny_rounded,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildNotificationSwitch(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SwitchListTile(
        title: Text('Alarm Bildirimleri', style: theme.textTheme.bodyLarge),
        subtitle: Text(
          _notificationsEnabled ? 'Bildirimler açık' : 'Bildirimler kapalı',
          style: theme.textTheme.bodyMedium,
        ),
        value: _notificationsEnabled,
        onChanged: (value) {
          setState(() {
            _notificationsEnabled = value;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Bildirimler ${value ? "açıldı" : "kapatıldı"}.')),
          );
        },
        activeThumbColor: theme.colorScheme.primary,
        secondary: Icon(
          _notificationsEnabled ? Icons.notifications_active_rounded : Icons.notifications_off_rounded,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildInfoTile(BuildContext context, String title, String subtitle) {
    final theme = Theme.of(context);
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        title: Text(title, style: theme.textTheme.bodyLarge),
        trailing: Text(subtitle, style: theme.textTheme.bodyMedium),
      ),
    );
  }

  Widget _buildActionTile(BuildContext context, String title, IconData icon, VoidCallback onTap, {Color? color}) {
    final theme = Theme.of(context);
    final iconColor = color ?? theme.colorScheme.primary;
    final textColor = color ?? theme.textTheme.bodyLarge?.color;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(icon, color: iconColor),
        title: Text(title, style: theme.textTheme.bodyLarge?.copyWith(color: textColor)),
        onTap: onTap,
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
      ),
    );
  }

  // Helper to Count Verified Devices
  int _countVerifiedDevices(List<Cihaz> devices) {
      if (devices.isEmpty) return 0;
      
      // Map<NodeID, IsTestMode>
      // We accept the node as verified if ANY of its sub-devices (channels) reports true.
      final Map<String, bool> nodeStatus = {};

      for(var d in devices) {
         String nodeId = d.nodeId;
         
         // Helper: Filter out obviously bad data if needed
         // if (nodeId.contains('test')) continue;

         bool current = nodeStatus[nodeId] ?? false;
         nodeStatus[nodeId] = current || d.testMode;
      }
      
      // Count how many are true
      return nodeStatus.values.where((v) => v).length;
  }
  // --- HOPS MANAGER UI ---
  void _showHopsManager(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hop / Menzil Yönetimi'),
        content: SizedBox(
          width: double.maxFinite,
          child: StreamBuilder<List<Cihaz>>(
            stream: FirebaseService().cihazlarStream,
            builder: (context, snapshot) {
              final devices = snapshot.data ?? [];
              if (devices.isEmpty) return const Center(child: Text('Cihaz bulunamadı.'));
              
              // Unique Nodes only
              final uniqueNodes = <String>{};
              final uniqueDevices = <Cihaz>[];
              for(var d in devices) {
                if(uniqueNodes.add(d.nodeId)) {
                   uniqueDevices.add(d);
                }
              }

              return ListView.builder(
                shrinkWrap: true,
                itemCount: uniqueDevices.length,
                itemBuilder: (ctx, index) {
                  return _HopsControlItem(device: uniqueDevices[index]);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat')),
        ],
      ),
    );
  }

  void _showSystemMonitor(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => const _SystemMonitorDialog(),
    );
  }
}

class _HopsControlItem extends StatefulWidget {
  final Cihaz device;
  const _HopsControlItem({required this.device});

  @override
  State<_HopsControlItem> createState() => _HopsControlItemState();
}

class _HopsControlItemState extends State<_HopsControlItem> {
  late double _currentHops;
  bool _isLoading = false;
  int? _pendingHops;

  @override
  void initState() {
    super.initState();
    _currentHops = widget.device.hops.toDouble();
  }
  
  @override
  void didUpdateWidget(_HopsControlItem oldWidget) {
     super.didUpdateWidget(oldWidget);
     
     // 1. External Update (e.g. from Database ACK)
     if(oldWidget.device.hops != widget.device.hops) {
        // Update slider to match reality
        _currentHops = widget.device.hops.toDouble();
        
        // 2. Check if this resolves our pending request
        if (_isLoading && _pendingHops != null) {
            if (widget.device.hops == _pendingHops) {
                // SUCCESS!
                setState(() { _isLoading = false; _pendingHops = null; });
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Başarıyla Ayarlandı! ✅'), 
                    backgroundColor: Colors.green
                ));
            }
        }
     }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${widget.device.ad} (${widget.device.nodeId})', style: const TextStyle(fontWeight: FontWeight.bold)),
            Row(
              children: [
                const Text('Hops:'),
                Expanded(
                  child: Slider(
                    value: _currentHops,
                    min: 1,
                    max: 10,
                    divisions: 9,
                    label: _currentHops.round().toString(),
                    onChanged: _isLoading ? null : (val) {
                      setState(() {
                         _currentHops = val;
                      });
                    },
                  ),
                ),
                Text('${_currentHops.round()}'),
                const SizedBox(width: 8),
                _isLoading 
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : IconButton(
                  icon: const Icon(Icons.send, color: Colors.blue),
                  onPressed: () {
                     final targetHops = _currentHops.round();
                     setState(() {
                         _isLoading = true;
                         _pendingHops = targetHops;
                     });

                     FirebaseService().sendHopsCommand(widget.device.nodeId, targetHops);
                     
                     // Fallback Timeout (15s)
                     Future.delayed(const Duration(seconds: 15), () {
                         if (mounted && _isLoading && _pendingHops == targetHops) {
                             setState(() { _isLoading = false; _pendingHops = null; });
                             ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                 content: Text('Zaman aşımı! Komut iletilemedi veya cevap gelmedi.'),
                                 backgroundColor: Colors.red
                             ));
                         }
                     });
                  },
                )
              ],
            )
          ],
        ),
      ),
    );
  }
}

class _SystemMonitorDialog extends StatefulWidget {
  const _SystemMonitorDialog({super.key});

  @override
  State<_SystemMonitorDialog> createState() => _SystemMonitorDialogState();
}

class _SystemMonitorDialogState extends State<_SystemMonitorDialog> {
  final List<String> _logs = [];
  final ScrollController _scrollController = ScrollController();
  
  @override
  void initState() {
    super.initState();
    MqttService.instance.subscribeToMonitor((message) {
        if(mounted) {
            setState(() {
                _logs.add(message);
                if(_logs.length > 200) _logs.removeAt(0);
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
                 if(_scrollController.hasClients) {
                     _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
                 }
            });
        }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Canlı Sistem İzleme ⏱️'),
      content: SizedBox(
        width: double.maxFinite,
        height: 400,
        child: Container(
          color: Colors.black87,
          padding: const EdgeInsets.all(8),
          child: _logs.isEmpty 
          ? const Center(child: Text('Log bekleniyor...', style: TextStyle(color: Colors.white54)))
          : ListView.builder(
            controller: _scrollController,
            itemCount: _logs.length,
            itemBuilder: (ctx, index) {
               final log = _logs[index];
               Color color = Colors.greenAccent;
               if(log.contains('[CMD]')) color = Colors.yellowAccent;
               if(log.contains('[TX]')) color = Colors.cyanAccent;
               if(log.contains('[ACK]')) color = Colors.purpleAccent;
               if(log.contains('ERROR') || log.contains('Hata')) color = Colors.redAccent;
               
               return Padding(
                 padding: const EdgeInsets.symmetric(vertical: 2.0),
                 child: Text(log, style: TextStyle(color: color, fontFamily: 'Courier', fontSize: 13, fontWeight: FontWeight.w500)),
               );
            },
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat')),
      ],
    );
  }
}
