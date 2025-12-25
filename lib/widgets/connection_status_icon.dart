
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/mqtt_service.dart';

class ConnectionStatusIcon extends StatelessWidget {
  const ConnectionStatusIcon({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DatabaseEvent>(
      stream: FirebaseDatabase.instance.ref('.info/connected').onValue,
      builder: (context, fbSnapshot) {
        final fbConnected = (fbSnapshot.hasData && fbSnapshot.data!.snapshot.value == true);
        
        return StreamBuilder<bool>(
            stream: MqttService.instance.connectionStateStream,
            initialData: MqttService.instance.isConnected,
            builder: (context, mqttSnapshot) {
                final mqttConnected = mqttSnapshot.data ?? false;
                
                Color color = Colors.red;
                IconData icon = Icons.link_off;
                String msg = "Bağlantı Yok";
                
                if (fbConnected && mqttConnected) {
                    color = Colors.green;
                    icon = Icons.cloud_done;
                    msg = "Sistem Online (MQTT+DB)";
                } else if (fbConnected || mqttConnected) {
                    color = Colors.orange;
                    icon = Icons.cloud_queue;
                    msg = fbConnected ? "Sadece Veritabanı (MQTT Yok)" : "Sadece MQTT (DB Yok)";
                }
                
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  child: Tooltip(
                    message: msg,
                    child: Icon(
                      icon,
                      color: color,
                      size: 24,
                    ),
                  ),
                );
            }
        );
      },
    );
  }
}
