import 'package:flutter/material.dart';
import 'manual_page.dart';
import 'auto_page.dart';
import 'map_page.dart';
import 'admin_dashboard_page.dart';
import '../services/agv_service.dart';
import '../main.dart';
import 'battery_page.dart';
import 'chat_widget.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StreamBuilder<Map<String, dynamic>>(
        stream: AgvService.statusStream,
        builder: (context, snapshot) {
          bool isLocked = AgvService.adminLock && AgvService.loggedInUsername != "admin";
          
          return Stack(
            children: [
              /// BACKGROUND
              SizedBox.expand(
                child: Image.asset(
                  "assets/bg_leaf.jpg",
                  fit: BoxFit.cover,
                ),
              ),

              /// DARK OVERLAY
              Container(
                color: Colors.black.withValues(alpha: 0.72),
              ),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [

                  /// TOP
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          ClipOval(
                            child: Image.asset(
                              "assets/logo.png",
                              width: 55,
                              height: 55,
                            ),
                          ),
                          const SizedBox(width: 14),
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "HOME",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: () {
                          Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(builder: (context) => const LoginPage()),
                          );
                        },
                        icon: const Icon(Icons.logout, color: Colors.white54, size: 28),
                      ),
                    ],
                  ),

                  const SizedBox(height: 30),

                  /// GRID
                  Expanded(
                    child: GridView.count(
                      crossAxisCount: 2,
                      crossAxisSpacing: 18,
                      mainAxisSpacing: 18,

                      children: [

                        /// CAMERA
                        GestureDetector(
                          onTap: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Update in the future"), backgroundColor: Colors.orange),
                            );
                          },
                          child: homeCard(
                            Icons.videocam,
                            "CAMERA",
                            "Live Monitoring",
                          ),
                        ),

                        /// MANUAL
                        GestureDetector(
                          onTap: () {

                            Navigator.push(
                              context,

                              MaterialPageRoute(
                                builder: (context) =>
                                    const ManualPage(),
                              ),
                            );
                          },

                          child: homeCard(
                            Icons.gamepad,
                            "MANUAL",
                            "Manual Control",
                          ),
                        ),

                        /// AUTO
                        GestureDetector(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const AutoPage(),
                              ),
                            );
                          },
                          child: homeCard(
                            Icons.auto_mode,
                            "AUTO",
                            "Auto Navigation",
                          ),
                        ),

                        /// MAP
                        GestureDetector(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const MapPage(),
                              ),
                            );
                          },
                          child: homeCard(
                            Icons.map,
                            "MAP",
                            "AGV Position",
                          ),
                        ),

                        /// SENSOR
                        GestureDetector(
                          onTap: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Update in the future"), backgroundColor: Colors.orange),
                            );
                          },
                          child: homeCard(
                            Icons.sensors,
                            "SENSORS",
                            "Temperature",
                          ),
                        ),

                        /// BATTERY
                        GestureDetector(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (context) => const BatteryPage()),
                            );
                          },
                          child: homeCard(
                            Icons.battery_charging_full,
                            "BATTERY",
                            "Battery Status",
                          ),
                        ),

                        if (AgvService.loggedInUsername == 'admin')
                          GestureDetector(
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (context) => const AdminDashboardPage()),
                              );
                            },
                            child: homeCard(
                              Icons.admin_panel_settings,
                              "ADMIN",
                              "Dashboard",
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  /// BOTTOM NAV
                  Container(
                    height: 72,

                    decoration: BoxDecoration(
                      color: const Color(0xFF08131D),

                      borderRadius:
                          BorderRadius.circular(24),

                      border: Border.all(
                        color: Colors.cyanAccent
                            .withValues(alpha: 0.25),
                      ),
                    ),

                    child: Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceAround,

                      children: [

                        Icon(
                          Icons.home,
                          color: Colors.cyanAccent,
                          size: 30,
                        ),

                        GestureDetector(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (context) => const ManualPage()),
                            );
                          },
                          child: const Icon(
                            Icons.control_camera,
                            color: Colors.white54,
                            size: 30,
                          ),
                        ),

                        GestureDetector(
                          onTap: () {
                            TextEditingController ipController = TextEditingController(text: AgvService.gatewayIP);
                            showDialog(
                              context: context,
                              builder: (context) {
                                return AlertDialog(
                                  backgroundColor: const Color(0xFF07131F),
                                  title: const Text("Settings", style: TextStyle(color: Colors.cyanAccent)),
                                  content: TextField(
                                    controller: ipController,
                                    style: const TextStyle(color: Colors.white),
                                    decoration: const InputDecoration(
                                      labelText: "Gateway IP Address",
                                      labelStyle: TextStyle(color: Colors.white54),
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () async {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              content: Text("Đang quét IP trong mạng local..."),
                                              backgroundColor: Colors.blueAccent,
                                              duration: Duration(seconds: 3),
                                            ),
                                          );
                                        }
                                        List<ScannedDevice> foundDevices = await AgvService.scanNetwork(AgvService.isServerMode);
                                        if (context.mounted) {
                                          if (foundDevices.isNotEmpty) {
                                            ipController.text = foundDevices.first.ip;
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text("Đã tìm thấy ESP: ${foundDevices.first.ip}"),
                                                backgroundColor: Colors.green,
                                              ),
                                            );
                                          } else {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text("Không tìm thấy thiết bị ESP!"),
                                                backgroundColor: Colors.red,
                                              ),
                                            );
                                          }
                                        }
                                      },
                                      child: const Text("AUTO SCAN", style: TextStyle(color: Colors.blueAccent)),
                                    ),
                                    TextButton(
                                      onPressed: () async {
                                        bool isOnline = await AgvService.checkConnection(ipController.text);
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(isOnline ? "ESP is ONLINE" : "ESP is OFFLINE"),
                                              backgroundColor: isOnline ? Colors.green : Colors.red,
                                              duration: const Duration(seconds: 2),
                                            ),
                                          );
                                        }
                                      },
                                      child: const Text("TEST", style: TextStyle(color: Colors.yellowAccent)),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text("CANCEL", style: TextStyle(color: Colors.white54)),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        AgvService.gatewayIP = ipController.text;
                                        AgvService.connectWebSocket();
                                        Navigator.pop(context);
                                      },
                                      child: const Text("SAVE", style: TextStyle(color: Colors.cyanAccent)),
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                          child: Icon(
                            Icons.settings,
                            color: Colors.white54,
                            size: 30,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isLocked)
            Positioned.fill(
              child: Container(
                color: Colors.black.withValues(alpha: 0.85),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.lock, color: Colors.redAccent, size: 80),
                    SizedBox(height: 20),
                    Text(
                      "HỆ THỐNG ĐANG BỊ KHÓA BỞI ADMIN",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.redAccent,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.blueAccent,
        child: const Icon(Icons.chat, color: Colors.white),
        onPressed: () {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (context) => Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
              child: ChatWidget(myUsername: AgvService.loggedInUsername ?? "app_user"), 
            ),
          );
        },
      ),
    );
  }

  Widget homeCard(
    IconData icon,
    String title,
    String subtitle,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xCC07131F),

        borderRadius:
            BorderRadius.circular(24),

        border: Border.all(
          color:
              Colors.cyanAccent.withValues(alpha: 0.22),
        ),
      ),

      child: Padding(
        padding: const EdgeInsets.all(18),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          mainAxisAlignment:
              MainAxisAlignment.spaceBetween,

          children: [

            Icon(
              icon,
              color: Colors.cyanAccent,
              size: 38,
            ),

            Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,

              children: [

                Text(
                  title,

                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  subtitle,

                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
