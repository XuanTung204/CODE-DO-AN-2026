import 'package:flutter/material.dart';
import '../services/agv_service.dart';
import 'dart:async';

class AutoPage extends StatefulWidget {
  const AutoPage({super.key});

  @override
  State<AutoPage> createState() => _AutoPageState();
}

class _AutoPageState extends State<AutoPage> {
  double yaw = 0;
  double speed = 0;
  String agvStatus = "OFFLINE";
  String lockStatus = "locked";
  double batV = 0;
  int batP = 0;
  double kp = 0;
  double ki = 0;
  double kd = 0;
  TextEditingController kpController = TextEditingController();
  TextEditingController kiController = TextEditingController();
  TextEditingController kdController = TextEditingController();
  StreamSubscription? statusSub;
  
  double targetSpeed = 20;
  double pwm = 120;
  bool usePID = true;
  int wheelType = 1;
  TextEditingController routeController = TextEditingController(text: "T,50|C,90|T,50|C,90");

  @override
  void initState() {
    super.initState();
    AgvService.setMode(3);

    statusSub = AgvService.statusStream.listen((data) {
      if (!mounted) return;
      setState(() {
        agvStatus = data["status"].toString();
        yaw = double.tryParse(data["yaw"].toString()) ?? 0;
        speed = double.tryParse(data["v_xm"].toString()) ?? 0;
        lockStatus = data["lock"].toString();
        batV = double.tryParse(data["bat_v"].toString()) ?? 0;
        batP = int.tryParse(data["bat_p"].toString()) ?? 0;
        kp = double.tryParse(data["kp"].toString()) ?? 0;
        ki = double.tryParse(data["ki"].toString()) ?? 0;
        kd = double.tryParse(data["kd"].toString()) ?? 0;
      });
    });
  }

  @override
  void dispose() {
    statusSub?.cancel();
    super.dispose();
  }

  Widget pidTextField(String label, TextEditingController controller) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.white54),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget statusCard({
    required IconData icon,
    required String title,
    required String value,
    required Color valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.cyan.withValues(alpha: 0.15),
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: Colors.cyanAccent, size: 28),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  void _showPIDSettingsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF07131F),
              title: const Text("PID Settings", style: TextStyle(color: Colors.cyanAccent)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      title: const Text("Use PID Navigation", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      value: usePID,
                      activeThumbColor: Colors.cyanAccent,
                      tileColor: Colors.white.withValues(alpha: 0.05),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      onChanged: (val) {
                        setDialogState(() {
                          usePID = val;
                        });
                        setState(() {
                          usePID = val;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    const Text("Kích thước bánh xe (Wheel Size):", style: TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Text("118 mm (Chuẩn)", style: TextStyle(fontSize: 12)),
                            selected: wheelType == 1,
                            selectedColor: Colors.cyanAccent,
                            backgroundColor: Colors.white10,
                            labelStyle: TextStyle(color: wheelType == 1 ? Colors.black : Colors.white, fontWeight: FontWeight.bold),
                            onSelected: (val) {
                              if (val) {
                                setDialogState(() => wheelType = 1);
                                setState(() => wheelType = 1);
                                AgvService.setWheelType(1);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: const Text("66 mm (Bánh nhỏ)", style: TextStyle(fontSize: 12)),
                            selected: wheelType == 2,
                            selectedColor: Colors.orangeAccent,
                            backgroundColor: Colors.white10,
                            labelStyle: TextStyle(color: wheelType == 2 ? Colors.black : Colors.white, fontWeight: FontWeight.bold),
                            onSelected: (val) {
                              if (val) {
                                setDialogState(() => wheelType = 2);
                                setState(() => wheelType = 2);
                                AgvService.setWheelType(2);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    if (usePID) ...[
                      const SizedBox(height: 20),
                      Text("Current: Kp=$kp Ki=$ki Kd=$kd", style: const TextStyle(color: Colors.cyanAccent)),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(child: pidTextField("Kp", kpController)),
                          const SizedBox(width: 10),
                          Expanded(child: pidTextField("Ki", kiController)),
                          const SizedBox(width: 10),
                          Expanded(child: pidTextField("Kd", kdController)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("CLOSE", style: TextStyle(color: Colors.white54)),
                ),
                if (usePID)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.orangeAccent),
                    onPressed: () {
                      AgvService.startAutoTune(speed: 200);
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Đang tự động dò PID (~3s)..."), backgroundColor: Colors.orange),
                      );
                    },
                    child: const Text("AUTO-TUNE", style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                  ),
                if (usePID)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.cyanAccent),
                    onPressed: () {
                      double p = double.tryParse(kpController.text) ?? 0;
                      double i = double.tryParse(kiController.text) ?? 0;
                      double d = double.tryParse(kdController.text) ?? 0;
                      AgvService.setPID(p, i, d);
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("PID Sent!"), backgroundColor: Colors.green),
                      );
                    },
                    child: const Text("UPDATE", style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            color: Colors.black.withValues(alpha: 0.74),
          ),

          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  /// HEADER
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(context);
                        },
                        child: const Icon(
                          Icons.arrow_back_ios,
                          color: Colors.cyanAccent,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Image.asset(
                        "assets/logo.png",
                        width: 52,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              "AUTO NAVIGATION",
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    "$batP%",
                                    style: TextStyle(
                                      color: batP > 20 ? Colors.greenAccent : Colors.redAccent,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    batP > 20 ? Icons.battery_full : Icons.battery_alert,
                                    color: batP > 20 ? Colors.greenAccent : Colors.redAccent,
                                    size: 22,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "${batV.toStringAsFixed(1)}V",
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 10),
                          IconButton(
                            icon: const Icon(Icons.settings, color: Colors.white54, size: 28),
                            onPressed: () {
                              _showPIDSettingsDialog(context);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),

                  /// STATUS
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(
                        color: Colors.cyan.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Column(
                      children: [
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            "SYSTEM STATUS",
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: 2,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          childAspectRatio: 1.08,
                          children: [
                            statusCard(
                              icon: Icons.wifi,
                              title: "Connection",
                              value: agvStatus,
                              valueColor: Colors.greenAccent,
                            ),
                            statusCard(
                              icon: Icons.memory,
                              title: "AGV Status",
                              value: lockStatus.toUpperCase(),
                              valueColor: lockStatus == "unlocked" ? Colors.greenAccent : Colors.orangeAccent,
                            ),
                            statusCard(
                              icon: Icons.speed,
                              title: "Speed",
                              value: "${speed.toStringAsFixed(2)} m/s",
                              valueColor: Colors.cyanAccent,
                            ),
                            statusCard(
                              icon: Icons.navigation,
                              title: "Angle",
                              value: "${yaw.toStringAsFixed(1)}°",
                              valueColor: Colors.yellowAccent,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  /// ROUTE CONTROL
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(
                        color: Colors.cyan.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "ROUTE CONFIGURATION",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 24),
                        
                        /// SPEED
                        Text(
                          usePID ? "Target Speed (mm/s)" : "PWM Speed",
                          style: const TextStyle(color: Colors.white70),
                        ),
                        Slider(
                          value: usePID ? targetSpeed : pwm,
                          min: 0,
                          max: usePID ? 600 : 255,
                          divisions: usePID ? 600 : 255,
                          label: usePID ? targetSpeed.round().toString() : pwm.round().toString(),
                          activeColor: Colors.cyanAccent,
                          inactiveColor: Colors.white24,
                          onChanged: (value) {
                            setState(() {
                              if (usePID) {
                                targetSpeed = value;
                              } else {
                                pwm = value;
                              }
                            });
                          },
                          onChangeEnd: (value) {
                            if (usePID) {
                              AgvService.setSpeed(value.toInt());
                            } else {
                              AgvService.setPWM(value.toInt());
                            }
                          },
                        ),
                        const SizedBox(height: 16),

                        /// ROUTE INPUT
                        const Text(
                          "Route String (e.g. T,50|C,90)",
                          style: TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: routeController,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.05),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.send, color: Colors.cyanAccent),
                              onPressed: () {
                                AgvService.sendRoute(routeController.text);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text("Route Sent!"),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),

                        /// CONTROLS
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green.withValues(alpha: 0.8),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                ),
                                onPressed: () {
                                  AgvService.startRoute(usePID ? "PID" : "NOPID");
                                },
                                child: const Text("START ROUTE", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.red.withValues(alpha: 0.8),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                ),
                                onPressed: () {
                                  AgvService.stop();
                                },
                                child: const Text("STOP", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.cyanAccent, side: const BorderSide(color: Colors.cyanAccent),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                ),
                                onPressed: () {
                                  AgvService.startRoute(usePID ? "LOOP_PID" : "LOOP_NOPID");
                                },
                                child: const Text("START LOOP"),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 36),
                ],
              ),
            ),
          ),
          if (AgvService.adminLock && AgvService.loggedInUsername != "admin")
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
      ),
    );
  }
}
