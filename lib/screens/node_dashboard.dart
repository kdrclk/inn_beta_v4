import 'package:flutter/material.dart';
import 'package:myapp/models/node_model.dart';
import 'package:myapp/services/firebase_service.dart';
import 'package:myapp/widgets/connection_status_icon.dart';

class NodeDashboardScreen extends StatefulWidget {
  const NodeDashboardScreen({super.key});

  @override
  State<NodeDashboardScreen> createState() => _NodeDashboardScreenState();
}

class _NodeDashboardScreenState extends State<NodeDashboardScreen> {
  final FirebaseService _service = FirebaseService();
  
  // Refactored: Unified Dialog for Add & Edit
  void _showNodeDialog({SystemNode? existingNode}) {
    final bool isEdit = existingNode != null;
    final idController = TextEditingController(text: isEdit ? existingNode.id : '');
    final nameController = TextEditingController(text: isEdit ? existingNode.name : '');
    final locationController = TextEditingController(text: isEdit ? existingNode.location : '');
    NodeType selectedType = isEdit ? existingNode.type : NodeType.node;
    
    showDialog(
      context: context, 
      builder: (ctx) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(isEdit ? 'Node Düzenle' : 'Yeni Node Ekle'),
          content: SingleChildScrollView( 
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                   TextField(
                    controller: idController,
                    enabled: !isEdit, // ID cannot be changed in Edit Mode
                    decoration: const InputDecoration(labelText: 'Node ID (Hex)', hintText: 'örn: 9540C2F0'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'İsim', hintText: 'örn: Bahçe Gateway'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: locationController,
                    decoration: const InputDecoration(labelText: 'Lokasyon', hintText: 'örn: Depo üstü'),
                  ),
                  const SizedBox(height: 15),
                  const Text('Node Tipi:', style: TextStyle(fontWeight: FontWeight.bold)),
                  DropdownButton<NodeType>(
                    value: selectedType,
                    isExpanded: true,
                    items: NodeType.values.map((t) => DropdownMenuItem(
                      value: t, 
                      child: Text(_getTypeLabel(t))
                    )).toList(), 
                    onChanged: (v) => setState(() => selectedType = v!)
                  ),
                ],
              ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('İptal')),
            ElevatedButton(
              onPressed: () {
                if(idController.text.isNotEmpty && nameController.text.isNotEmpty) {
                   final node = SystemNode(
                     id: idController.text.toUpperCase(), 
                     name: nameController.text,
                     location: locationController.text,
                     type: selectedType,
                     lastSeen: isEdit ? existingNode.lastSeen : DateTime.now().millisecondsSinceEpoch
                   );
                   _service.addNode(node); // Overwrites if ID exists (Update)
                   Navigator.pop(ctx);
                   ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(isEdit ? 'Node Güncellendi!' : 'Node Eklendi!')));
                }
              }, 
              child: Text(isEdit ? 'Güncelle' : 'Kaydet')
            )
          ],
        ),
      )
    );
  }

  String _getTypeLabel(NodeType t) {
      switch (t) {
        case NodeType.gateway: return 'Gateway (Ana Merkez)';
        case NodeType.repeater: return 'Repeater (Aktarıcı)';
        case NodeType.node: return 'Uç Birim (Node)';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Node Yönetimi'),
        actions: const [
           ConnectionStatusIcon(),
           SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showNodeDialog(), // Add Mode
        icon: const Icon(Icons.add),
        label: const Text('Yeni Node'),
      ),
      body: StreamBuilder<List<SystemNode>>(
        stream: _service.nodesStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
          }
          
          if (!snapshot.hasData || snapshot.data!.isEmpty) {
              return const Center(
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                          Icon(Icons.device_hub, size: 64, color: Colors.grey),
                          SizedBox(height: 16),
                          Text('Henüz Tanımlı Node Yok.', style: TextStyle(fontSize: 18, color: Colors.grey)),
                          Text('Sağ alttaki butondan ekleyebilirsiniz.')
                      ],
                  )
              );
          }
          
          final nodes = snapshot.data!;
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: nodes.length,
            itemBuilder: (context, index) {
               final node = nodes[index];
               return Card(
                 child: ListTile(
                   leading: Icon(_getIconForType(node.type), color: Theme.of(context).colorScheme.primary),
                   title: Text('${node.name} (${node.id})', style: const TextStyle(fontWeight: FontWeight.bold)),
                   subtitle: Text('${_getTypeLabel(node.type)} - ${node.location}'),
                   trailing: Row(
                     mainAxisSize: MainAxisSize.min,
                     children: [
                       IconButton(
                         icon: const Icon(Icons.edit, color: Colors.blue),
                         onPressed: () => _showNodeDialog(existingNode: node),
                       ),
                       IconButton(
                           icon: const Icon(Icons.delete, color: Colors.red),
                           onPressed: () => _confirmDelete(context, node),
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
  
  IconData _getIconForType(NodeType t) {
      switch (t) {
        case NodeType.gateway: return Icons.router; // Gateway icon
        case NodeType.repeater: return Icons.wifi_tethering;
        case NodeType.node: return Icons.developer_board;
    }
  }

  void _confirmDelete(BuildContext context, SystemNode node) {
      showDialog(
          context: context, 
          builder: (ctx) => AlertDialog(
              title: const Text('Node Silinecek'),
              content: Text('${node.name} (${node.id}) silinsin mi? \nBu işlem bağlı cihazları etkilemez ama listede görünmez.'),
              actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hayır')),
                  TextButton(
                      onPressed: () {
                          _service.deleteNode(node.id);
                          Navigator.pop(ctx);
                      }, 
                      child: const Text('Evet, Sil', style: TextStyle(color: Colors.red))
                  )
              ],
          )
      );
  }
}

