import 'package:flutter/material.dart';
import '../theme/theme.dart';
import 'network_screen.dart';
import 'lan_screen.dart';
import 'cloud_browser_screen.dart';

class UnifiedNetworkScreen extends StatelessWidget {
  const UnifiedNetworkScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Browse Network'),
          backgroundColor: OneDarkColors.bgDark,
          foregroundColor: OneDarkColors.fg,
          elevation: 0,
          bottom: TabBar(
            indicatorColor: OneDarkColors.cyan,
            labelColor: OneDarkColors.cyan,
            unselectedLabelColor: OneDarkColors.fgDim,
            isScrollable: true,
            tabs: [
              Tab(icon: Icon(Icons.wifi), text: 'LAN share'),
              Tab(icon: Icon(Icons.cloud), text: 'Cloud'),
              Tab(icon: Icon(Icons.dns), text: 'Network'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            LANSharingScreen(),
            CloudBrowserScreen(),
            NetworkScreen(),
          ],
        ),
      ),
    );
  }
}
