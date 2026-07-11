import 'package:flutter/material.dart';
import '../services/agv_service.dart';
import 'dart:async';

class ManualPage extends StatefulWidget {
  const ManualPage({super.key});

  @override
  State<ManualPage> createState() => _ManualPageState();
}

class _ManualPageState extends State<ManualPage> {
  double yaw = 0;
  double speed = 0;
  String agvStatus = "OFFLINE";
  String lockStatus = "locked";
  double vL = 0;
  double vR = 0;
  int pL = 0;
  int pR = 0;
  double batV = 0;
  int batP = 0;
  StreamSubscription? statusSub;
  bool expanded = false;
  double pwm = 120;
  double targetSpeed = 20;
  bool usePID = false;
  int wheelType = 1;
  double kp = 0;
  double ki = 0;
  double kd = 0;
  TextEditingController kpController = TextEditingController();
  TextEditingController kiController = TextEditingController();
  TextEditingController kdController = TextEditingController();

  @override
  void initState() {
    super.initState();
    AgvService.setMode(usePID ? 2 : 1);
    
    statusSub = AgvService.statusStream.listen((data) {
      if (!mounted) return;
      setState(() {
        agvStatus = data["status"].toString();
        yaw = double.tryParse(data["yaw"].toString()) ?? 0;
        speed = double.tryParse(data["v_xm"].toString()) ?? 0;
        lockStatus = data["lock"].toString();
        vL = double.tryParse(data["v_l"].toString()) ?? 0;
        vR = double.tryParse(data["v_r"].toString()) ?? 0;
        pL = int.tryParse(data["p_l"].toString()) ?? 0;
        pR = int.tryParse(data["p_r"].toString()) ?? 0;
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
      height: 145,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.cyan.withValues(alpha: 0.20),
          width: 1.1,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            color: Colors.cyanAccent,
            size: 26,
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            child: Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget controlBtn({
    required String title,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 75,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.4),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 30),
            const SizedBox(height: 4),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget wheelCard({
    required String title,
    required String speed,
    required String pwm,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Colors.cyan.withValues(alpha: 0.15),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              "Speed : $speed",
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              "PWM : $pwm",
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget controlButton(IconData icon, VoidCallback onPress) {
    return GestureDetector(
      onTapDown: (_) {
        onPress();
      },
      onTapUp: (_) {
        AgvService.stop();
      },
      onTapCancel: () {
        AgvService.stop();
      },
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          color: Colors.blueGrey,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Icon(
          icon,
          size: 38,
          color: Colors.white,
        ),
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
                      title: const Text("Use PID Control", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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
                          AgvService.setMode(usePID ? 2 : 1);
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
                            Text(
                              "MANUAL CONTROL",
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
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: () {
                            setState(() {
                              expanded = !expanded;
                            });
                          },
                          child: Icon(
                            expanded
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            color: Colors.cyanAccent,
                            size: 28,
                          ),
                        ),
                        AnimatedCrossFade(
                          duration: const Duration(milliseconds: 300),
                          crossFadeState: expanded
                              ? CrossFadeState.showFirst
                              : CrossFadeState.showSecond,
                          firstChild: Column(
                            children: [
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  wheelCard(
                                    title: "LEFT WHEEL",
                                    speed: "${vL.toStringAsFixed(1)} mm/s",
                                    pwm: pL.toString(),
                                  ),
                                  const SizedBox(width: 10),
                                  wheelCard(
                                    title: "RIGHT WHEEL",
                                    speed: "${vR.toStringAsFixed(1)} mm/s",
                                    pwm: pR.toString(),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          secondChild: const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  ////// JOYSTICK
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
                      children: [
                        const Text(
                          "JOYSTICK CONTROL",
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 24),
                        controlButton(
                          Icons.keyboard_arrow_up,
                          () {
                            AgvService.forward();
                          },
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            controlButton(
                              Icons.keyboard_arrow_left,
                              () {
                                AgvService.left();
                              },
                            ),
                            const SizedBox(width: 20),
                            GestureDetector(
                              onTap: () {
                                AgvService.stop();
                              },
                              child: Container(
                                width: 82,
                                height: 82,
                                decoration: BoxDecoration(
                                  color: Colors.red.withValues(alpha: 0.14),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.redAccent,
                                    width: 1.8,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.stop,
                                  color: Colors.redAccent,
                                  size: 34,
                                ),
                              ),
                            ),
                            const SizedBox(width: 20),
                            controlButton(
                              Icons.keyboard_arrow_right,
                              () {
                                AgvService.right();
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        controlButton(
                          Icons.keyboard_arrow_down,
                          () {
                            AgvService.backward();
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  /// PWM / SPEED SLIDER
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
                      children: [
                        Text(
                          usePID ? "TARGET SPEED" : "PWM SPEED",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          usePID ? "${targetSpeed.toInt()} mm/s" : "${pwm.toInt()} PWM",
                          style: const TextStyle(
                            color: Colors.cyanAccent,
                            fontSize: 30,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Slider(
                          value: usePID ? targetSpeed : pwm,
                          min: 0,
                          max: usePID ? 600 : 255,
                          divisions: usePID ? 600 : 255,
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text("0", style: TextStyle(color: Colors.white54)),
                            Text(usePID ? "60" : "255", style: const TextStyle(color: Colors.white54)),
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
