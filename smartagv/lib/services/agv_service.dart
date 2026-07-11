import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import '../main.dart';

class ScannedDevice {
  final String ip;
  final String type;
  final String hostname;
  ScannedDevice(this.ip, this.type, this.hostname);
}

class AgvService {
  static List<int> batteryHistory = [];
  static List<int> incidentHistory = List.filled(60, 0); // 60 slots for last 60 seconds
  static bool wasOffline = true;
  static int lastLs = 0;
  static bool adminLock = false;

  // Cấu hình mạng
  static bool isServerMode = false;
  static String? sessionCookie;
  static String? loggedInUsername;
  static String gatewayIP = "10.253.61.71"; // Cả ESP và NodeServer đều lưu vào đây
  
  static WebSocketChannel? channel;
  static bool _shouldReconnect = true;
  static final StreamController<Map<String, dynamic>> _statusController = StreamController<Map<String, dynamic>>.broadcast();
  static Stream<Map<String, dynamic>> get statusStream => _statusController.stream;

  static void connectWebSocket() {
    if (gatewayIP.isEmpty) return;
    _shouldReconnect = true;
    try {
      channel?.sink.close(); 
      final wsUrl = isServerMode ? "ws://$gatewayIP:3000/ws" : "ws://$gatewayIP/api/ws";
      channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      
      channel!.stream.listen((message) {
        if (wasOffline) {
          scaffoldMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text("✅ Đã kết nối lại hệ thống!"), backgroundColor: Colors.green, duration: Duration(seconds: 2)));
        }
        wasOffline = false;
        final data = jsonDecode(message);
        
        int currentLs = int.tryParse(data["ls"]?.toString() ?? "0") ?? 0;
        if (currentLs == 1 && lastLs == 0) {
          scaffoldMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text("⚠️ CÓ VẬT CẢN! Hệ thống đang tạm dừng."), backgroundColor: Colors.redAccent, duration: Duration(seconds: 4)));
          incidentHistory.add(1);
        } else {
          incidentHistory.add(0);
        }
        if (incidentHistory.length > 60) incidentHistory.removeAt(0);

        lastLs = currentLs;

        if (data["adminLock"] != null) {
          adminLock = data["adminLock"] == true;
        }

        int batP = int.tryParse(data["bat_p"].toString()) ?? 0;
        batteryHistory.add(batP);
        if (batteryHistory.length > 600) {
          batteryHistory.removeAt(0);
        }
        _statusController.add(data);
      }, onError: (error) {
        if (!wasOffline) {
          scaffoldMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text("❌ MẤT KẾT NỐI HỆ THỐNG!"), backgroundColor: Colors.red, duration: Duration(seconds: 3)));
        }
        wasOffline = true;
        if (_shouldReconnect) {
          Future.delayed(const Duration(seconds: 2), connectWebSocket);
        }
      }, onDone: () {
        if (!wasOffline) {
          scaffoldMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text("❌ MẤT KẾT NỐI HỆ THỐNG!"), backgroundColor: Colors.red, duration: Duration(seconds: 3)));
        }
        wasOffline = true;
        if (_shouldReconnect) {
          Future.delayed(const Duration(seconds: 2), connectWebSocket);
        }
      });
    } catch (e) {
      if (!wasOffline) {
        scaffoldMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text("❌ MẤT KẾT NỐI HỆ THỐNG!"), backgroundColor: Colors.red, duration: Duration(seconds: 3)));
      }
      wasOffline = true;
      if (_shouldReconnect) {
        Future.delayed(const Duration(seconds: 2), connectWebSocket);
      }
    }
  }

  static void disconnectWebSocket() {
    _shouldReconnect = false;
    channel?.sink.close();
  }
  
  static Future<void> setMode(int mode) async {
    await sendRawCommand("MODE:$mode");
  }

  static Future<bool> checkConnection(String ip) async {
    try {
      final endpoint = isServerMode ? "http://$ip:3000/api/identify" : "http://$ip/api/data";
      final response = await http.get(Uri.parse(endpoint), headers: _getHeaders()).timeout(const Duration(seconds: 3));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  // Lấy Header có Cookie nếu là ServerMode
  static Map<String, String> _getHeaders({String contentType = 'application/json'}) {
    Map<String, String> headers = {'Content-Type': contentType};
    if (isServerMode && sessionCookie != null) {
      headers['cookie'] = sessionCookie!;
    }
    return headers;
  }

  static String get _baseUrl => isServerMode ? "http://$gatewayIP:3000" : "http://$gatewayIP";

  // ==========================
  // QUÉT TÌM THIẾT BỊ (ESP / NODE SERVER)
  // ==========================
  static Future<List<ScannedDevice>> scanNetwork(bool serverMode) async {
    String? localIp;
    try {
      for (var interface in await NetworkInterface.list()) {
        for (var addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            localIp = addr.address;
            break;
          }
        }
        if (localIp != null) break;
      }
    } catch (e) {
      debugPrint("Lỗi lấy IP nội bộ: $e");
    }

    if (localIp == null) return [];

    String subnet = localIp.substring(0, localIp.lastIndexOf('.'));
    List<Future<ScannedDevice?>> tasks = [];
    
    for (int i = 1; i <= 254; i++) {
      tasks.add(_checkDevice("$subnet.$i", serverMode));
    }

    List<ScannedDevice?> results = await Future.wait(tasks);
    List<ScannedDevice> foundDevices = [];
    for (var res in results) {
      if (res != null) foundDevices.add(res);
    }

    return foundDevices;
  }

  static Future<ScannedDevice?> _checkDevice(String ip, bool serverMode) async {
    try {
      if (serverMode) {
        final response = await http.get(Uri.parse("http://$ip:3000/api/identify")).timeout(const Duration(milliseconds: 2000));
        if (response.statusCode == 200) {
          var data = jsonDecode(response.body);
          if (data['device'] == 'AGV_SERVER') {
            return ScannedDevice(ip, "Server", data['hostname']);
          }
        }
      } else {
        final socket = await Socket.connect(ip, 80, timeout: const Duration(milliseconds: 500));
        socket.destroy();
        return ScannedDevice(ip, "Device", "ESP32 or Web Device");
      }
    } catch (e) {
      // ignore
    }
    return null;
  }

  // ==========================
  // CÀI ĐẶT PID
  // ==========================
  static Future<void> setPID(double kp, double ki, double kd) async {
    await sendRawCommand("SET_PID:$kp,$ki,$kd");
  }

  // ==========================
  // CÀI ĐẶT TỐC ĐỘ (mm/s) & BÁNH XE
  // ==========================
  static Future<void> setSpeed(int speed) async {
    await sendRawCommand("SET_SPEED:$speed");
  }

  static Future<void> setWheelType(int wheelType) async {
    // 1: Bánh 118mm, 2: Bánh 66mm
    await sendRawCommand("SET_WHEEL:$wheelType");
  }

  static Future<void> startAutoTune({int speed = 200}) async {
    await sendRawCommand("AUTOTUNE:START,$speed");
  }

  // ==========================
  // LỘ TRÌNH (ROUTE)
  // ==========================
  static Future<void> sendRoute(String routeStr) async {
    await sendRawCommand("ROUTE:$routeStr");
  }

  static Future<void> startRoute(String type) async {
    // type: PID, NOPID, LOOP_PID, LOOP_NOPID
    await sendRawCommand("START_ROUTE:$type");
  }

  // ==========================
  // GỬI LỆNH ĐIỀU KHIỂN
  // ==========================

  static Future<void> sendRawCommand(String cmd) async {
    try {
      await http.post(
        Uri.parse("$_baseUrl/api/command"),
        headers: _getHeaders(contentType: "text/plain"),
        body: cmd,
      );
    } catch (e) {
      debugPrint("SEND ERROR: $e");
    }
  }

  // ==========================
  // TIẾN
  // ==========================

  static Future<void> forward() async {
    await sendRawCommand("MOVE:FWD,99999");
  }

  // ==========================
  // LÙI
  // ==========================

  static Future<void> backward() async {
    await sendRawCommand("MOVE:BACK,99999");
  }

  // ==========================
  // QUAY TRÁI 90°
  // ==========================

  static Future<void> left() async {
    await sendRawCommand("MOVE:TURN,-90");
  }

  // ==========================
  // QUAY PHẢI 90°
  // ==========================

  static Future<void> right() async {
    await sendRawCommand("MOVE:TURN,90");
  }

  // ==========================
  // STOP
  // ==========================

  static Future<void> stop() async {
    await sendRawCommand("MOVE:STOP");
  }

  // ==========================
  // PWM
  // ==========================

  static Future<void> setPWM(int pwm) async {
    await sendRawCommand("SET_PWM:$pwm");
  }

  // ==========================
  // ĐỌC DỮ LIỆU ROBOT
  // ==========================

  static Future<Map<String, dynamic>> getStatus() async {
    try {
      final response = await http.get(
        Uri.parse("$_baseUrl/api/data"),
        headers: _getHeaders(),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data["status"] == "OFFLINE") {
          wasOffline = true;
        } else {
          if (wasOffline) {
            batteryHistory.clear();
            wasOffline = false;
          }
          int batP = int.tryParse(data["bat_p"].toString()) ?? 0;
          batteryHistory.add(batP);
          if (batteryHistory.length > 600) { // Limit to 600 points (~5 mins at 2Hz)
            batteryHistory.removeAt(0);
          }
        }
        return data;
      }

      wasOffline = true;
      return {
        "status": "OFFLINE",
        "lock": "locked",
        "mode": 0,
        "kp": 1.8,
        "ki": 0.12,
        "kd": 0.04,
        "v_l": 0.0,
        "p_l": 0,
        "v_r": 0.0,
        "p_r": 0,
        "v_xm": 0.0,
        "yaw": 0.0,
        "tg_p": 0,
        "ls": 0,
        "f_rail": 0,
        "b_rail": 0,
        "bat_v": 0.0,
        "bat_p": 0
      };
    } catch (e) {
      wasOffline = true;
      return {
        "status": "OFFLINE",
        "lock": "locked",
        "mode": 0,
        "kp": 1.8,
        "ki": 0.12,
        "kd": 0.04,
        "v_l": 0.0,
        "p_l": 0,
        "v_r": 0.0,
        "p_r": 0,
        "v_xm": 0.0,
        "yaw": 0.0,
        "tg_p": 0,
        "ls": 0,
        "f_rail": 0,
        "b_rail": 0,
        "bat_v": 0.0,
        "bat_p": 0
      };
    }
  }
}
