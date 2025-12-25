
import 'package:flutter/material.dart';
import 'package:myapp/screens/tabs/home_tab.dart';
import 'package:myapp/screens/tabs/log_tab.dart';
import 'package:myapp/screens/tabs/settings_tab.dart';
import 'package:myapp/screens/node_dashboard.dart';
import 'package:myapp/screens/node_dashboard.dart';
import 'package:myapp/screens/device_config_screen.dart';
import 'package:myapp/theme/app_theme.dart';
import 'package:myapp/widgets/connection_status_icon.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _selectedIndex = 0;

  static final List<Widget> _widgetOptions = <Widget>[
    const HomeTab(),
    const LogTab(),
    const SettingsTab(),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('IIoT Cihaz Paneli'),
        actions: [
          const ConnectionStatusIcon(),
          IconButton(
            icon: const Icon(Icons.hub_rounded),
            tooltip: 'Node Yönetimi',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const NodeDashboardScreen()),
              );
            },
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: _widgetOptions,
      ),
      floatingActionButton: _selectedIndex == 0 
        ? FloatingActionButton.extended(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const DeviceConfigScreen()));
            },
            label: const Text('Cihaz Ekle'),
            icon: const Icon(Icons.add_circle_outline),
          ) 
        : null,
      bottomNavigationBar: BottomNavigationBar(
        items: const <BottomNavigationBarItem>[
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_rounded),
            label: 'Ana Sayfa',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.history_rounded),
            label: 'Loglar',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.settings_rounded),
            label: 'Ayarlar',
          ),
        ],
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        backgroundColor: theme.brightness == Brightness.dark
            ? AppTheme.darkBackgroundColor
            : AppTheme.lightBackgroundColor,
        selectedItemColor: theme.colorScheme.primary,
        unselectedItemColor: theme.unselectedWidgetColor,
        selectedLabelStyle: const TextStyle(fontWeight: FontWeight.bold),
        type: BottomNavigationBarType.fixed,
      ),
    );
  }
}
