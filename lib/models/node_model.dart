import 'package:firebase_database/firebase_database.dart';

enum NodeType {
  gateway,
  node,
  repeater,
}

class SystemNode {
  final String id;
  final String name;
  final String location;
  final NodeType type;
  final bool isOnline;
  final int lastSeen;

  SystemNode({
    required this.id,
    required this.name,
    this.location = '',
    this.type = NodeType.node,
    this.isOnline = false,
    this.lastSeen = 0,
  });

  factory SystemNode.fromMap(String key, Map<String, dynamic> data) {
    return SystemNode(
      id: key,
      name: data['ad'] ?? 'Bilinmeyen Node',
      location: data['lokasyon'] ?? '',
      type: _parseType(data['tur']),
      isOnline: data['online'] ?? false,
      lastSeen: data['son_gorulme'] ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'ad': name,
      'lokasyon': location,
      'tur': type.name, // 'gateway', 'node', 'repeater'
      'online': isOnline,
      'son_gorulme': lastSeen,
    };
  }

  static NodeType _parseType(String? val) {
    switch (val) {
      case 'gateway': return NodeType.gateway;
      case 'repeater': return NodeType.repeater;
      default: return NodeType.node;
    }
  }
  
  String get typeLabel {
    switch (type) {
        case NodeType.gateway: return 'Gateway (Ana Merkez)';
        case NodeType.repeater: return 'Repeater (Aktarıcı)';
        case NodeType.node: return 'Uç Birim (Node)';
    }
  }
}
