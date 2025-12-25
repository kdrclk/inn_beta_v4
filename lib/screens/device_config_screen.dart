import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:myapp/models/cihaz_model.dart';
import 'package:myapp/services/firebase_service.dart';
import 'package:myapp/services/mqtt_service.dart';

class DeviceConfigScreen extends StatefulWidget {
  final Cihaz? device; // Null if adding new
  final String? preselectedNodeId; // Optional pre-fill

  const DeviceConfigScreen({super.key, this.device, this.preselectedNodeId});

  @override
  State<DeviceConfigScreen> createState() => _DeviceConfigScreenState();
}

class _DeviceConfigScreenState extends State<DeviceConfigScreen> {
  final _formKey = GlobalKey<FormState>();
  final _db = FirebaseDatabase.instance.ref();
  
  // Form Fields
  late TextEditingController _nameController;
  late TextEditingController _locationController;
  
  String? _selectedNodeId;
  int _selectedChannel = 1;
  int _selectedPin = 25;
  int _selectedType = 2; // Default Relay
  int _pinMode = 0; // 0: Auto/Default, 1: Output, 2: Input Pull-up
  int _interval = 10;
  
  bool _isLoading = false;
  List<Map<String, String>> _availableNodes = []; // List of {id, name}


  // Pin Modes
  final Map<int, String> _pinModes = {
    0: 'Otomatik / Varsayılan',
    1: 'Dijital Çıkış (Output)',
    2: 'Dijital Giriş (Input)',
    3: 'Giriş + Pull-Up Direnci',
  };

  // Sensor Types Map (Matches Protocol)
  final Map<int, String> _sensorTypes = {
    1: 'Giriş (Input) - Kapı/Buton',
    2: 'Çıkış (Output) - Röle/Lamba',
    3: 'Analog Giriş (Voltaj)',
    4: 'Endüstriyel (4-20mA)',
    5: 'Sıcaklık/Nem (DHT)',
    6: 'I2C Sensör',
  };

  // ESP32 Safe Pins
  final List<int> _safePins = [
    4, 5, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 25, 26, 27, 32, 33, 34, 35
  ];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.device?.ad ?? '');
    _locationController = TextEditingController(text: widget.device?.lokasyon ?? '');
    
    _selectedNodeId = widget.device?.parentNodeId.isNotEmpty == true 
        ? widget.device!.parentNodeId 
        : widget.preselectedNodeId;
        
    _selectedChannel = widget.device?.configChannel ?? 1;
    if (_selectedChannel == 0) _selectedChannel = 1;
    
    _selectedPin = widget.device?.pin ?? 25;
    if (_selectedPin == -1) _selectedPin = 25;
    
    _selectedType = widget.device?.sensorType ?? 2;
    if (_selectedType == 0) _selectedType = 2;
    
    _interval = widget.device?.configInterval ?? 10;
    
    _fetchNodes();
  }

  Future<void> _fetchNodes() async {
    // FIX: Fetch explicit SystemNodes instead of inferring
    // This solves the 'Chicken-Egg' problem for empty Gateways
    final snapshot = await _db.child('sistem_nodelari').get();
    final List<Map<String, String>> nodes = [];
    
    if (widget.preselectedNodeId != null) {
        nodes.add({'id': widget.preselectedNodeId!, 'name': 'Ön Seçili Node'});
    }
    
    if (snapshot.exists) {
        final data = Map<dynamic, dynamic>.from(snapshot.value as Map);
        data.forEach((key, value) {
             final vMap = Map<String, dynamic>.from(value as Map);
             final name = vMap['ad'] ?? key;
             // Avoid duplicates if preselected
             if (key != widget.preselectedNodeId) {
                nodes.add({'id': key, 'name': '$name ($key)'});
             }
        });
    }
    
    setState(() {
      _availableNodes = nodes;
      // Auto-select if empty
      if (_selectedNodeId == null && _availableNodes.isNotEmpty) {
        _selectedNodeId = _availableNodes.first['id'];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.device == null ? 'Cihaz Ekle' : 'Cihazı Düzenle'),
      ),
      body: _isLoading 
        ? const Center(child: CircularProgressIndicator())
        : Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _buildSectionHeader('Kimlik Bilgileri'),
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Cihaz Adı', border: OutlineInputBorder()),
                  validator: (v) => v!.isEmpty ? 'Gerekli' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _locationController,
                  decoration: const InputDecoration(labelText: 'Lokasyon', border: OutlineInputBorder()),
                ),
                
                const SizedBox(height: 24),
                _buildSectionHeader('Donanım Konfigürasyonu'),
                
                DropdownButtonFormField<String>(
                  value: _selectedNodeId,
                  decoration: const InputDecoration(labelText: 'Bağlı Olduğu Node', border: OutlineInputBorder()),
                  items: _availableNodes.map((n) => DropdownMenuItem(value: n['id'], child: Text(n['name']!))).toList(),
                  onChanged: (v) => setState(() => _selectedNodeId = v),
                  validator: (v) => v == null ? 'Node seçmelisiniz' : null,
                ),
                const SizedBox(height: 16),
                
                Row(
                  children: [
                    Expanded(
                      child: InputDecorator(
                        decoration: const InputDecoration(labelText: 'Kanal No', border: OutlineInputBorder()),
                        child: Text('CH $_selectedPin (GPIO ile eşleşir)', style: const TextStyle(fontSize: 16)),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        value: _selectedPin,
                        decoration: const InputDecoration(labelText: 'Pin (GPIO)', border: OutlineInputBorder()),
                        items: _safePins.map((i) => DropdownMenuItem(value: i, child: Text('GPIO $i'))).toList(),
                        onChanged: (v) => setState(() {
                          _selectedPin = v!;
                          _selectedChannel = v; // Keep in sync
                        }),
                      ),
                    ),
                  ],
                ),
                
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  value: _selectedType,
                  decoration: const InputDecoration(labelText: 'Sensör Tipi', border: OutlineInputBorder()),
                  items: _sensorTypes.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                  onChanged: (v) => setState(() => _selectedType = v!),
                ),
                const SizedBox(height: 16),
                
                DropdownButtonFormField<int>(
                  value: _pinMode,
                  decoration: const InputDecoration(
                    labelText: 'Pin Modu (Opsiyonel)', 
                    border: OutlineInputBorder(),
                    helperText: 'Buton/Kontaktör için "Giriş + Pull-Up" seçiniz.'
                  ),
                  items: _pinModes.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                  onChanged: (v) => setState(() => _pinMode = v!),
                ),
                
                if (_selectedType >= 3) ...[
                   const SizedBox(height: 16),
                   Text('Veri Aralığı: $_interval saniye'),
                   Slider(
                     value: _interval.toDouble(),
                     min: 5,
                     max: 300,
                     divisions: 59,
                     label: '$_interval sn',
                     onChanged: (v) => setState(() => _interval = v.toInt()),
                   )
                ],

                const SizedBox(height: 32),
                ElevatedButton.icon(
                  onPressed: _saveDevice,
                  icon: const Icon(Icons.save),
                  label: const Text('Kaydet ve Konfigürasyonu Gönder'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.all(16),
                    backgroundColor: Theme.of(context).primaryColor,
                    foregroundColor: Colors.white,
                  ),
                ),
                if (widget.device != null)
                   TextButton(
                     onPressed: _deleteDevice,
                     child: const Text('Cihazı Sil', style: TextStyle(color: Colors.red)),
                   )
              ],
            ),
        ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
    );
  }

  Future<void> _saveDevice() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedNodeId == null) return;
    
    setState(() => _isLoading = true);
    
    try {
      // 1. Generate ID
      final pinStr = _selectedPin.toString().padLeft(2, '0');
      final newId = 'cihaz_${_selectedNodeId}_$pinStr';
      
      // 2. Prepare Data (App UI)
      final deviceData = {
        'ad': _nameController.text,
        'lokasyon': _locationController.text,
        'parent_node': _selectedNodeId,
        'channel': _selectedPin, // Channel always equals Pin for simplicity
        'pin': _selectedPin,
        'sensor_type': _selectedType,
        'interval': _interval,
        'tip': _getTipString(_selectedType),
        'is_online': false,
        'durum': 'YENI',
        'son_guncelleme': DateTime.now().millisecondsSinceEpoch,
      };
      
      // 3. Send CONFIG Command via MQTT DIRECTLY
      await MqttService.instance.connect();
      final cmdId = 'app_cfg_${DateTime.now().millisecondsSinceEpoch}';
      final cmdPayload = {
        'cmd': 'config',
        'komut_id': cmdId,
        'target_node': _selectedNodeId,
        'channel': _selectedPin,
        'pin': _selectedPin,
        'type': _selectedType,
        'interval': _interval,
        'pin_mode': _pinMode,
        'timestamp': DateTime.now().millisecondsSinceEpoch
      };
      MqttService.instance.publish('inn/cmd', cmdPayload);
      print('Config sent via MQTT: $cmdPayload');
      
      // 4. Update DB (Device Metadata)
      await _db.child('cihazlar_anlik/$newId').update(deviceData);
      
      // 5. Verification: Listen for "AKTIF" status (Bridge sets this on ACK)
      if (mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) {
             return const AlertDialog(
               content: Column(
                 mainAxisSize: MainAxisSize.min,
                 children: [
                   CircularProgressIndicator(),
                   SizedBox(height: 16),
                   Text("Node Doğrulaması Bekleniyor..."),
                   Text("Lütfen Bekleyin", style: TextStyle(fontSize: 12, color: Colors.grey)),
                 ],
               ),
             );
          }
        );
        
        bool verified = false;
        final deviceRef = _db.child('cihazlar_anlik/$newId');
        
        // Listen for "durum" to become "AKTIF" (or just change from YENI)
        final subscription = deviceRef.onValue.listen((event) {
             if (event.snapshot.value != null) {
                 final val = Map<dynamic, dynamic>.from(event.snapshot.value as Map);
                 if (val['durum'] == 'AKTIF') {
                     verified = true;
                 }
             }
        });
        
        // Wait Loop (10 seconds timeout)
        int attempts = 0;
        while (!verified && attempts < 20) {
            await Future.delayed(const Duration(milliseconds: 500));
            attempts++;
        }
        
        await subscription.cancel();
        
        // Close Dialog
        if (mounted) Navigator.pop(context);
        
        if (verified) {
             if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cihaz Başarıyla Eklendi ve Node Onayladı! ✅')));
                Navigator.pop(context); // Close Screen
             }
        } else {
             if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Zaman Aşımı: Node yanıt vermedi (Offline olabilir). ⚠️')));
             if (mounted) Navigator.pop(context);
        }
      }
      
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Hata: $e')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteDevice() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cihazı Sil?'),
        content: const Text('Bu işlem cihazı veritabanından kalıcı olarak silecek ve Node üzerinden yapılandırmayı kaldıracaktır. Emin misiniz?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('İptal')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil', style: TextStyle(color: Colors.red))),
        ],
      ),
    );

    if (confirm == true && widget.device != null) {
        setState(() => _isLoading = true);
        try {
            // FIX: Send DELETE Command via MQTT DIRECTLY
            if (widget.device!.parentNodeId.isNotEmpty) {
                 await MqttService.instance.connect();
                 final cmdId = 'app_del_${DateTime.now().millisecondsSinceEpoch}';
                 final cmdPayload = {
                    'cmd': 'config',
                    'komut_id': cmdId,
                    'target_node': widget.device!.parentNodeId,
                    'channel': widget.device!.configChannel, // Using configChannel which should be same as pin
                    'type': 0, // TYPE 0 = DELETE
                    'timestamp': DateTime.now().millisecondsSinceEpoch
                 };
                 MqttService.instance.publish('inn/cmd', cmdPayload);
                 print('Delete sent via MQTT: $cmdPayload');
            }

            // Remove from DB
            await FirebaseService().deleteDevice(widget.device!);
            if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cihaz Silindi (MQTT) 🗑️')));
                Navigator.pop(context);
            }
        } catch (e) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Hata: $e')));
        } finally {
            if (mounted) setState(() => _isLoading = false);
        }
    }
  }
  
  String _getTipString(int type) {
    switch (type) {
      case 1: return 'SENS_KAPI';
      case 2: return 'ROLE';
      case 3: return 'SENS_GENERIC';
      case 4: return 'SENS_420';
      case 5: return 'SENS_ISI';
      default: return 'SENS_GENERIC';
    }
  }
}
