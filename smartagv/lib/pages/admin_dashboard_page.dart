import 'package:flutter/material.dart';
import 'dart:async';
import '../services/agv_service.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  StreamSubscription? statusSub;
  bool isLockdownOn = false;

  @override
  void initState() {
    super.initState();
    isLockdownOn = AgvService.adminLock;
    statusSub = AgvService.statusStream.listen((data) {
      if (!mounted) return;
      setState(() {
        isLockdownOn = AgvService.adminLock;
      });
    });
  }

  @override
  void dispose() {
    statusSub?.cancel();
    super.dispose();
  }

  void _toggleLockdown() {
    if (isLockdownOn) {
      AgvService.sendRawCommand("ADMIN_OVERRIDE_OFF");
    } else {
      AgvService.sendRawCommand("ADMIN_OVERRIDE_ON");
    }
    setState(() {
      isLockdownOn = !isLockdownOn;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07131F),
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.5),
        elevation: 0,
        title: const Text("ADMIN DASHBOARD", style: TextStyle(color: Colors.cyanAccent)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.cyanAccent),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Lockdown Switch
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: isLockdownOn ? Colors.redAccent.withValues(alpha: 0.2) : Colors.greenAccent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: isLockdownOn ? Colors.redAccent : Colors.greenAccent, width: 2),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "GLOBAL LOCKDOWN",
                        style: TextStyle(color: isLockdownOn ? Colors.redAccent : Colors.greenAccent, fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 5),
                      const Text("Override & lock all user controls", style: TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                  Switch(
                    value: isLockdownOn,
                    activeThumbColor: Colors.redAccent,
                    inactiveThumbColor: Colors.greenAccent,
                    onChanged: (val) => _toggleLockdown(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),
            const Text("BATTERY HISTORY (REALTIME)", style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            
            // Battery Chart
            Container(
              height: 200,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.3)),
              ),
              child: CustomPaint(
                size: Size.infinite,
                painter: BatteryChartPainter(data: AgvService.batteryHistory),
              ),
            ),

            const SizedBox(height: 30),
            const Text("OBSTACLE INCIDENTS (LAST 60 SECONDS)", style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),

            // Incident Chart
            Container(
              height: 150,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.3)),
              ),
              child: CustomPaint(
                size: Size.infinite,
                painter: IncidentChartPainter(data: AgvService.incidentHistory),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BatteryChartPainter extends CustomPainter {
  final List<int> data;
  BatteryChartPainter({required this.data});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    Paint linePaint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    
    Paint fillPaint = Paint()
      ..color = Colors.greenAccent.withValues(alpha: 0.1)
      ..style = PaintingStyle.fill;

    Path path = Path();
    Path fillPath = Path();

    double dx = size.width / (data.length > 1 ? data.length - 1 : 1);
    
    for (int i = 0; i < data.length; i++) {
      double x = i * dx;
      double y = size.height - (data[i] / 100.0 * size.height);
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant BatteryChartPainter oldDelegate) => true;
}

class IncidentChartPainter extends CustomPainter {
  final List<int> data;
  IncidentChartPainter({required this.data});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    Paint barPaint = Paint()
      ..color = Colors.redAccent
      ..style = PaintingStyle.fill;

    int maxBars = 60; // We keep last 60 seconds
    double spacing = 2.0;
    double barWidth = (size.width - (maxBars - 1) * spacing) / maxBars;

    // We draw from right to left (latest data is at the end of the list)
    for (int i = 0; i < data.length; i++) {
      if (data[i] > 0) {
        double x = i * (barWidth + spacing);
        // Height is full size height if there's an incident
        Rect rect = Rect.fromLTWH(x, 0, barWidth, size.height);
        canvas.drawRect(rect, barPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant IncidentChartPainter oldDelegate) => true;
}
