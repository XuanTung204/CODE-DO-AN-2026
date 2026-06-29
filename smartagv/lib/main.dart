import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'services/agv_service.dart';
import 'pages/home_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  /// FULL SCREEN
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.immersiveSticky,
  );

  runApp(const SmartAGV());
}

final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class SmartAGV extends StatelessWidget {
  const SmartAGV({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      title: 'Automated Misting Robot',
      theme: ThemeData.dark(),
      home: const LoginPage(),
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController userController = TextEditingController();
  final TextEditingController passController = TextEditingController();

  void _login() {
    String user = userController.text.trim();
    String pass = passController.text.trim();

    if (user.isEmpty || pass.isEmpty) return;

    if (user.toLowerCase() == "manual" && pass.toLowerCase() == "manual") {
      AgvService.isServerMode = false;
      _showScanDialog(false, user, pass);
    } else {
      AgvService.isServerMode = true;
      _showScanDialog(true, user, pass);
    }
  }

  void _showScanDialog(bool serverMode, String username, String password) {
    TextEditingController customIpController = TextEditingController();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return FutureBuilder<List<ScannedDevice>>(
              future: AgvService.scanNetwork(serverMode),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return AlertDialog(
                    backgroundColor: const Color(0xFF07131F),
                    title: const Text("Đang quét IP...", style: TextStyle(color: Colors.cyanAccent)),
                    content: const SizedBox(
                      height: 100,
                      child: Center(child: CircularProgressIndicator(color: Colors.cyanAccent)),
                    ),
                  );
                }

                List<ScannedDevice> devices = snapshot.data ?? [];

                return AlertDialog(
                  backgroundColor: const Color(0xFF07131F),
                  title: Text(serverMode ? "Chọn Máy Chủ" : "Chọn ESP32", style: const TextStyle(color: Colors.cyanAccent)),
                  content: SizedBox(
                    width: double.maxFinite,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!serverMode) ...[
                          TextField(
                            controller: customIpController,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              hintText: "Nhập IP thủ công (VD: 192.168.1.10)",
                              hintStyle: const TextStyle(color: Colors.grey),
                              enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.cyanAccent)),
                              suffixIcon: IconButton(
                                icon: const Icon(Icons.send, color: Colors.cyanAccent),
                                onPressed: () {
                                  if (customIpController.text.isNotEmpty) {
                                    Navigator.pop(context);
                                    AgvService.gatewayIP = customIpController.text.trim();
                                    _navigateToHome();
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text("Hoặc chọn thiết bị tìm thấy:", style: TextStyle(color: Colors.white70)),
                          const Divider(color: Colors.cyanAccent),
                        ],
                        if (devices.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16.0),
                            child: Text("Không tìm thấy thiết bị nào.", style: TextStyle(color: Colors.redAccent)),
                          )
                        else
                          Expanded(
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: devices.length,
                              itemBuilder: (context, index) {
                                final d = devices[index];
                                return ListTile(
                                  leading: const Icon(Icons.router, color: Colors.cyanAccent),
                                  title: Text(d.hostname, style: const TextStyle(color: Colors.white)),
                                  subtitle: Text(d.ip, style: const TextStyle(color: Colors.white54)),
                                  onTap: () async {
                                    Navigator.pop(context); // Close dialog
                                    AgvService.gatewayIP = d.ip;
                                    if (serverMode) {
                                      await _performServerLogin(d.ip, username, password);
                                    } else {
                                      _navigateToHome();
                                    }
                                  },
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text("HỦY", style: TextStyle(color: Colors.white54))),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _performServerLogin(String ip, String username, String password) async {
    try {
      final response = await http.post(
        Uri.parse("http://$ip:3000/login"),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"username": username, "password": password}),
      );

      if (response.statusCode == 200) {
        String? rawCookie = response.headers['set-cookie'];
        if (rawCookie != null) {
          int index = rawCookie.indexOf(';');
          AgvService.sessionCookie = (index == -1) ? rawCookie : rawCookie.substring(0, index);
        }
        AgvService.loggedInUsername = username;
        _navigateToHome();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Colors.red, content: Text(response.body)));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(backgroundColor: Colors.red, content: Text("Lỗi kết nối Server")));
      }
    }
  }

  void _navigateToHome() {
    AgvService.connectWebSocket();
    Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 700),
        pageBuilder: (_, __, ___) => const HomePage(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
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
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: SingleChildScrollView(
                child: SizedBox(
                  height: MediaQuery.of(context).size.height - 100,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      /// TOP
                      Column(
                        children: [
                          ClipOval(
                            child: Image.asset(
                              'assets/logo.png',
                              width: 110,
                              height: 110,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Image.asset(
                            'assets/title.png',
                            width: 330,
                          ),
                        ],
                      ),

                      /// CENTER
                      Column(
                        children: [
                          _buildTextField(
                            controller: userController,
                            icon: Icons.person,
                            hint: "Username",
                          ),
                          const SizedBox(height: 18),
                          _buildTextField(
                            controller: passController,
                            icon: Icons.lock,
                            hint: "Password",
                            obscure: true,
                          ),
                          const SizedBox(height: 30),

                          /// LOGIN BUTTON
                          GestureDetector(
                            onTap: _login,
                            child: Container(
                              width: double.infinity,
                              height: 64,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(26),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFF42FFE7),
                                    Color(0xFF17E3D6),
                                  ],
                                ),
                              ),
                              child: const Center(
                                child: Text(
                                  "LOGIN",
                                  style: TextStyle(
                                    color: Colors.black,
                                    fontSize: 25,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      /// BOTTOM
                      const Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.security,
                                color: Colors.cyanAccent,
                                size: 22,
                              ),
                              SizedBox(width: 10),
                              Text(
                                "Secure Industrial Access",
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 20),
                          Text(
                            "Developed By Nguyen Minh Tien",
                            style: TextStyle(
                              color: Colors.cyanAccent,
                              fontSize: 15,
                              letterSpacing: 1,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required IconData icon,
    required String hint,
    bool obscure = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xCC07131F),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.cyanAccent.withValues(alpha: 0.25),
        ),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 22),
          prefixIcon: Icon(icon, color: Colors.cyanAccent),
          hintText: hint,
          hintStyle: const TextStyle(color: Colors.grey),
        ),
      ),
    );
  }
}
