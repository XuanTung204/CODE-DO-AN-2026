import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math';
import '../services/agv_service.dart';

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  double yaw = 0;
  double vxm = 0;
  String agvStatus = "OFFLINE";
  StreamSubscription? statusSub;

  List<Offset> pathPoints = [];
  double posX = 0;
  double posY = 0;
  Timer? deadReckoningTimer;
  double dt = 0.1; // 100ms

  @override
  void initState() {
    super.initState();
    statusSub = AgvService.statusStream.listen((data) {
      if (!mounted) return;
      setState(() {
        agvStatus = data["status"].toString();
        yaw = double.tryParse(data["yaw"].toString()) ?? 0;
        
        double rawVxm = double.tryParse(data["v_xm"].toString()) ?? 0;
        if (agvStatus == 'back') {
          vxm = -rawVxm;
        } else {
          vxm = rawVxm;
        }
      });
    });

    deadReckoningTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (!mounted) return;
      if (agvStatus == "OFFLINE" || agvStatus == "stop" || vxm == 0) return;

      double yawRad = yaw * pi / 180.0;
      posX += (vxm * cos(yawRad)) * dt;
      posY += (vxm * sin(yawRad)) * dt;

      setState(() {
        pathPoints.add(Offset(posX, posY));
        if (pathPoints.length > 500) {
          pathPoints.removeAt(0);
        }
      });
    });
  }

  @override
  void dispose() {
    statusSub?.cancel();
    deadReckoningTimer?.cancel();
    super.dispose();
  }

  void _clearMap() {
    setState(() {
      pathPoints.clear();
      posX = 0;
      posY = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07131F),
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.5),
        elevation: 0,
        title: const Text("DEAD RECKONING 2D MAP", style: TextStyle(color: Colors.cyanAccent)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.cyanAccent),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: _clearMap,
          )
        ],
      ),
      body: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              boundaryMargin: const EdgeInsets.all(double.infinity),
              minScale: 0.1,
              maxScale: 5.0,
              child: CustomPaint(
                size: const Size(4000, 4000),
                painter: MapPainter(
                  points: pathPoints,
                  currentX: posX,
                  currentY: posY,
                  yaw: yaw,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 20,
            left: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("X: ${posX.toStringAsFixed(1)} mm", style: const TextStyle(color: Colors.cyanAccent, fontSize: 16)),
                  Text("Y: ${posY.toStringAsFixed(1)} mm", style: const TextStyle(color: Colors.greenAccent, fontSize: 16)),
                  Text("Yaw: ${yaw.toStringAsFixed(1)}°", style: const TextStyle(color: Colors.yellowAccent, fontSize: 16)),
                  Text("Speed: ${vxm.toStringAsFixed(1)} mm/s", style: const TextStyle(color: Colors.white, fontSize: 16)),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

class MapPainter extends CustomPainter {
  final List<Offset> points;
  final double currentX;
  final double currentY;
  final double yaw;

  MapPainter({required this.points, required this.currentX, required this.currentY, required this.yaw});

  @override
  void paint(Canvas canvas, Size size) {
    Paint gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..strokeWidth = 1;

    double gridStep = 200.0;
    for (double i = 0; i < size.width; i += gridStep) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), gridPaint);
    }
    for (double i = 0; i < size.height; i += gridStep) {
      canvas.drawLine(Offset(0, i), Offset(size.width, i), gridPaint);
    }

    // Origin is at center of the canvas
    canvas.translate(size.width / 2, size.height / 2);

    // Draw 4000x4000 mm boundary box (-2000 to +2000)
    Paint borderPaint = Paint()
      ..color = Colors.cyan.withValues(alpha: 0.5)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    canvas.drawRect(const Rect.fromLTRB(-2000, -2000, 2000, 2000), borderPaint);

    Paint axisPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 2;
    canvas.drawLine(Offset(-size.width / 2, 0), Offset(size.width / 2, 0), axisPaint);
    canvas.drawLine(Offset(0, -size.height / 2), Offset(0, size.height / 2), axisPaint);

    if (points.isEmpty) return;

    Paint pathPaint = Paint()
      ..color = Colors.cyanAccent
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    Path path = Path();
    // Y is inverted in canvas compared to math coordinate system if we want Up to be positive Y
    path.moveTo(points[0].dx, -points[0].dy);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, -points[i].dy);
    }
    canvas.drawPath(path, pathPaint);

    // Draw robot dot
    Paint robotPaint = Paint()..color = Colors.greenAccent;
    canvas.drawCircle(Offset(currentX, -currentY), 8, robotPaint);

    // Draw robot direction line
    Paint dirPaint = Paint()
      ..color = Colors.yellowAccent
      ..strokeWidth = 2;
    double yawRad = yaw * pi / 180.0;
    double endX = currentX + 20 * cos(yawRad);
    double endY = currentY + 20 * sin(yawRad);
    canvas.drawLine(Offset(currentX, -currentY), Offset(endX, -endY), dirPaint);
  }

  @override
  bool shouldRepaint(covariant MapPainter oldDelegate) {
    return true;
  }
}
