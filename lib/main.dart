
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/firebase_options.dart';
import 'package:myapp/providers/theme_provider.dart'; // Doğru ThemeProvider'ı içe aktar
import 'package:myapp/screens/dashboard_screen.dart';
import 'package:myapp/theme/app_theme.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/screens/login_screen.dart';
import 'package:myapp/services/notification_service.dart';
import 'package:myapp/widgets/connection_monitor.dart';
import 'package:provider/provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // Offline Persistence'ı aktif et (Sadece Mobil/Desktop için, Web'de desteklenmeyebilir)
  if (!kIsWeb) {
    FirebaseDatabase.instance.setPersistenceEnabled(true);
  }
  
  // Bildirim servisini başlat
  await NotificationService().init();

  runApp(
    ChangeNotifierProvider(
      create: (context) => ThemeProvider(), // lib/providers içindeki sınıfı kullan
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Provider'dan gelen tema verisini dinle
    final themeProvider = Provider.of<ThemeProvider>(context);

    return MaterialApp(
      title: 'Endüstriyel IoT Takip',
      theme: AppTheme.lightTheme,       // Açık tema olarak ayarla
      darkTheme: AppTheme.darkTheme,      // Koyu tema olarak ayarla
      themeMode: themeProvider.themeMode, // Tema modunu provider'dan al

      home: ConnectionMonitor(
        child: StreamBuilder<User?>(
          stream: AuthService().authStateChanges,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasData) {
              return const DashboardScreen();
            }
            return const LoginScreen();
          },
        ),
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}
