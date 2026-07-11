const express = require('express');
const session = require('express-session');
const mysql = require('mysql2/promise');
const path = require('path');
const cors = require('cors');
const http = require('http'); // Thêm module http thuần để bắn lệnh xuống ESP32
const os = require('os');
const crypto = require('crypto');
const WebSocket = require('ws');

const app = express();

// ==========================================
// BỘ NHỚ LƯU TRỮ PHIÊN ĐĂNG NHẬP (Chống trùng)
// Cấu trúc: { 'username': { sessionId: '...', lastPing: Date.now() } }
// ==========================================
const activeSessions = new Map();

// Dọn dẹp session bị "Treo" mỗi 1 phút
setInterval(() => {
    const now = Date.now();
    for (const [user, data] of activeSessions.entries()) {
        // Nếu quá 2 phút không có ping/tương tác, coi như treo và giải phóng
        if (now - data.lastPing > 2 * 60 * 1000) {
            activeSessions.delete(user);
            console.log(`[QUẢN LÝ PHIÊN] Đã giải phóng tài khoản ${user} do timeout.`);
        }
    }
}, 60000);

// ==========================================
// 0. CẤU HÌNH IP CỦA ESP32 GATEWAY
// ==========================================
// Địa chỉ này có thể thay đổi động từ Giao diện Web
let ESP32_IP = "10.253.61.71";
const ESP32_PORT = 80;

// ==========================================
// 1. CẤU HÌNH CƠ BẢN & MIDDLEWARE
// ==========================================
app.use(cors());
app.use(express.urlencoded({ extended: true }));
app.use(express.json());
app.use(express.text()); // Đọc chuỗi lệnh dạng chữ thô (text/plain) từ Fetch API của Web gửi lên
app.use(express.static(path.join(__dirname, 'public')));

// Cấu hình Session giữ đăng nhập (Đồng bộ tên bí mật đồ án của Tùng)
app.use(session({
    secret: 'MUSHROOM_AGV_SECRET_2026_TUNG_NLU',
    resave: false,
    saveUninitialized: false,
    cookie: { maxAge: 3600000 }
}));

// Kết nối cơ sở dữ liệu MySQL (Giữ nguyên cấu hình phân quyền của Tùng)
const pool = mysql.createPool({
    host: 'localhost',
    user: 'TungNguynZ',
    password: 'Birthday22062004',
    database: 'sensor_data',
    waitForConnections: true,
    connectionLimit: 10
});

function hashPassword(pass) {
    return crypto.createHash('sha256').update(pass).digest('hex');
}

// Khởi tạo bảng Users
pool.query(`
    CREATE TABLE IF NOT EXISTS users (
        id INT AUTO_INCREMENT PRIMARY KEY,
        username VARCHAR(50) UNIQUE NOT NULL,
        password_hash VARCHAR(255) NOT NULL,
        role ENUM('admin', 'user') DEFAULT 'user',
        status ENUM('active', 'locked') DEFAULT 'active',
        last_login DATETIME,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
`).then(async () => {
    // Kiểm tra xem đã có admin chưa
    const [rows] = await pool.query("SELECT * FROM users WHERE username = 'admin'");
    if (rows.length === 0) {
        await pool.query("INSERT INTO users (username, password_hash, role) VALUES (?, ?, ?)",
            ['admin', hashPassword('admin123'), 'admin']);
        console.log("[DB] Đã tạo tài khoản mặc định: admin / admin123");
    }
    const [rows2] = await pool.query("SELECT * FROM users WHERE username = '22138115'");
    if (rows2.length === 0) {
        await pool.query("INSERT INTO users (username, password_hash, role) VALUES (?, ?, ?)",
            ['22138115', hashPassword('22138115'), 'admin']);
        console.log("[DB] Đã tạo tài khoản SV: 22138115 / 22138115");
    }
}).catch(console.error);

// ==========================================
// 2. BIẾN ĐỒNG BỘ TRẠNG THÁI TELEMETRY AGV
// ==========================================
let pendingCommand = "MOVE:STOP"; // Lệnh đang chờ truyền xuống Robot thi hành

let robotStatus = {
    status: "OFFLINE",
    lock: "locked",
    mode: 0,      // Mặc định khởi động là Mode 0 (Chờ/Khóa cứng)
    kp: 1.8,
    ki: 0.12,
    kd: 0.04,
    v_l: 0.0,
    p_l: 0,
    v_r: 0.0,
    p_r: 0,
    v_xm: 0.0,
    battery: 0.0,
    tg_p: 255,     // Xung đích thực tế phản hồi từ ESP32
    ls: 0,
    f_rail: 0,
    b_rail: 0
};
let latestNotification = "Robot AGV đang ở trạng thái cấu hình chờ mạch.";

// Middleware kiểm tra quyền đăng nhập hệ thống
const checkAuth = (req, res, next) => {
    if (req.session && req.session.isLoggedIn) {
        if (req.session.username && activeSessions.has(req.session.username)) {
            const data = activeSessions.get(req.session.username);
            data.lastPing = Date.now();
            activeSessions.set(req.session.username, data);
        }
        return next();
    }
    // Dành cho yêu cầu AJAX/App -> Trả về JSON lỗi thay vì redirect
    if (req.xhr || (req.headers.accept && req.headers.accept.indexOf('json') > -1) || (req.headers['user-agent'] && req.headers['user-agent'].includes('Dart'))) {
        return res.status(401).json({ error: 'Unauthorized' });
    }
    res.redirect('/login');
};

const checkAdmin = (req, res, next) => {
    if (req.session.isLoggedIn && req.session.role === 'admin') next();
    else res.status(403).json({ error: "Không có quyền truy cập. Yêu cầu quyền Admin." });
};

// ==========================================
// 3. HÀM CHUYÊN DỤNG: ĐẨY LỆNH TRỰC TIẾP XUỐNG ESP32
// ==========================================
function sendCommandToESP32(commandStr) {
    const options = {
        hostname: ESP32_IP,
        port: ESP32_PORT,
        path: '/api/command',
        method: 'POST',
        timeout: 3000,
        headers: {
            'Content-Type': 'text/plain',
            'Content-Length': Buffer.byteLength(commandStr)
        }
    };

    const request = http.request(options, (response) => {
        console.log(`[TRUYỀN THÔNG] Đã bắn lệnh [${commandStr}] xuống ESP32. HTTP Status: ${response.statusCode}`);
    });

    request.on('timeout', () => {
        request.destroy();
        console.error(`[TIMEOUT] ESP32 (${ESP32_IP}) không phản hồi lệnh [${commandStr}].`);
    });

    request.on('error', (e) => {
        console.error(`[LỖI TRUYỀN THÔNG] Không thể đẩy lệnh xuống ESP32 (${ESP32_IP}): ${e.message}`);
    });

    request.write(commandStr);
    request.end();
}

// ==========================================
// 4. ROUTES ĐIỀU HƯỚNG GIAO DIỆN
// ==========================================
app.get('/login', (req, res) => {
    res.sendFile(path.join(__dirname, 'public', 'login.html'));
});
app.get('/', (req, res) => res.redirect('/login'));
app.get('/dashboard', checkAuth, (req, res) => {
    res.sendFile(path.join(__dirname, 'public', 'index.html'));
});
app.get('/admin', checkAuth, checkAdmin, (req, res) => {
    res.sendFile(path.join(__dirname, 'public', 'admin.html'));
});
app.get('/ota', checkAuth, (req, res) => {
    res.sendFile(path.join(__dirname, 'public', 'update.html'));
});

// ==========================================
// 5. HỆ THỐNG API XỬ LÝ SỐ LIỆU VÀ ĐIỀU KHIỂN
// ==========================================

// API Đăng nhập hệ thống
app.post('/login', async (req, res) => {
    const { username, password } = req.body;
    try {
        const [rows] = await pool.query("SELECT * FROM users WHERE username = ?", [username]);
        if (rows.length > 0) {
            const user = rows[0];
            if (user.status === 'locked') {
                return res.status(403).send("Tài khoản của bạn đã bị khóa bởi Admin!");
            }
            if (user.password_hash === hashPassword(password)) {
                // KIỂM TRA CHỐNG ĐĂNG NHẬP TRÙNG
                if (activeSessions.has(user.username)) {
                    // Nếu đang dùng trên máy khác
                    const existingSession = activeSessions.get(user.username);
                    if (existingSession.sessionId !== req.sessionID) {
                        return res.status(403).send("Tài khoản này đang được sử dụng ở thiết bị khác!");
                    }
                }

                req.session.isLoggedIn = true;
                req.session.userId = user.id;
                req.session.username = user.username;
                req.session.role = user.role;

                // Đăng ký vào activeSessions
                activeSessions.set(user.username, {
                    sessionId: req.sessionID,
                    lastPing: Date.now()
                });

                // Cập nhật last_login
                await pool.query("UPDATE users SET last_login = NOW() WHERE id = ?", [user.id]);

                // Báo cho các client (đặc biệt là admin) cập nhật lại danh sách user
                if (global.broadcastToClients) {
                    global.broadcastToClients({ userStatusChanged: true });
                }

                if (req.headers['user-agent'] && (req.headers['user-agent'].includes('okhttp') || req.headers['user-agent'].includes('Dart'))) {
                    return res.status(200).json({ success: true, role: user.role });
                }
                return res.redirect('/modes.html');
            }
        }
        res.status(401).send("Sai tài khoản hoặc mật khẩu!");
    } catch (e) {
        res.status(500).send("Lỗi máy chủ: " + e.message);
    }
});

// API Đăng xuất
app.get('/logout', (req, res) => {
    if (req.session && req.session.username) {
        activeSessions.delete(req.session.username);
    }
    req.session.destroy();
    if (global.broadcastToClients) {
        global.broadcastToClients({ userStatusChanged: true });
    }
    res.redirect('/login');
});

// API Nhận diện Máy Chủ AGV (Cho phép App tự scan)
app.get('/api/identify', (req, res) => {
    res.json({
        device: "AGV_SERVER",
        hostname: os.hostname()
    });
});

// API Giữ kết nối (Ping) - App và Web gọi mỗi 30s để giữ tài khoản
app.get('/api/ping', (req, res) => {
    if (req.session && req.session.username) {
        if (activeSessions.has(req.session.username)) {
            const data = activeSessions.get(req.session.username);
            data.lastPing = Date.now();
            activeSessions.set(req.session.username, data);
            return res.json({ success: true, message: "pong" });
        }
    }
    res.status(401).json({ success: false, message: "Unauthorized" });
});

// ==========================================
// 5. MÁY HÚT TELEMETRY BẰNG WEBSOCKET
// ==========================================
let espWs = null;
let reconnectInterval = null;

function connectEspWS() {
    if (espWs) {
        espWs.removeAllListeners();
        espWs.on('error', () => { });
        try { espWs.terminate(); } catch (e) { }
    }

    console.log(`[WEBSOCKET] Đang kết nối tới ESP32 tại ws://${ESP32_IP}/api/ws ...`);
    espWs = new WebSocket(`ws://${ESP32_IP}/api/ws`);

    espWs.on('open', () => {
        console.log(`[WEBSOCKET] Kết nối ESP32 thành công!`);
        addEventLog("Hệ thống đã kết nối trực tuyến với AGV ESP32", "info");
        if (reconnectInterval) {
            clearInterval(reconnectInterval);
            reconnectInterval = null;
        }
    });

    espWs.on('message', (rawData) => {
        try {
            const espData = JSON.parse(rawData);
            if (espData.f_rail !== undefined || espData.b_rail !== undefined) {
                console.log(`[TELEMETRY DEBUG] status=${espData.status} | f_rail=${espData.f_rail} | b_rail=${espData.b_rail}`);
            }
            robotStatus.status = espData.status || robotStatus.status;
            robotStatus.lock = espData.lock || robotStatus.lock;
            robotStatus.mode = espData.mode !== undefined ? espData.mode : robotStatus.mode;
            robotStatus.kp = espData.kp !== undefined ? espData.kp : robotStatus.kp;
            robotStatus.ki = espData.ki !== undefined ? espData.ki : robotStatus.ki;
            robotStatus.kd = espData.kd !== undefined ? espData.kd : robotStatus.kd;
            robotStatus.v_l = espData.v_l !== undefined ? espData.v_l : robotStatus.v_l;
            robotStatus.p_l = espData.p_l !== undefined ? espData.p_l : robotStatus.p_l;
            robotStatus.v_r = espData.v_r !== undefined ? espData.v_r : robotStatus.v_r;
            robotStatus.p_r = espData.p_r !== undefined ? espData.p_r : robotStatus.p_r;
            robotStatus.v_xm = espData.v_xm !== undefined ? espData.v_xm : robotStatus.v_xm;
            robotStatus.battery = espData.bat_p !== undefined ? espData.bat_p : (espData.battery !== undefined ? espData.battery : robotStatus.battery);
            robotStatus.tg_p = espData.tg_p !== undefined ? espData.tg_p : robotStatus.tg_p;

            const prevLs = robotStatus.ls;
            robotStatus.ls = espData.ls !== undefined ? espData.ls : robotStatus.ls;
            robotStatus.f_rail = espData.f_rail !== undefined ? espData.f_rail : robotStatus.f_rail;
            robotStatus.b_rail = espData.b_rail !== undefined ? espData.b_rail : robotStatus.b_rail;

            if (robotStatus.ls === 1 && prevLs === 0) {
                addEventLog("⚠️ CẢNH BÁO: Phát hiện vật cản, AGV tạm dừng!", "warn");
            } else if (robotStatus.ls === 0 && prevLs === 1) {
                addEventLog("✅ Đã loại bỏ vật cản, AGV tiếp tục hoạt động.", "info");
            }

            // Broadcast tới các máy khách Web
            if (global.broadcastToClients) {
                global.broadcastToClients(robotStatus);
            }

            if (robotStatus.status !== 'stop' && robotStatus.status !== 'OFFLINE') {
                pool.query(
                    "INSERT INTO agv_logs (status, lock_status, mode, kp, ki, kd, v_l, p_l, v_r, p_r, v_xm, battery) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    [robotStatus.status, robotStatus.lock, robotStatus.mode, robotStatus.kp, robotStatus.ki, robotStatus.kd, robotStatus.v_l, robotStatus.p_l, robotStatus.v_r, robotStatus.p_r, robotStatus.v_xm, robotStatus.battery]
                ).catch(err => { });
            }
        } catch (e) { }
    });

    espWs.on('error', (e) => {
        console.error(`[MẤT KẾT NỐI] WebSocket ESP32 Lỗi: ${e.message}`);
    });

    espWs.on('close', () => {
        console.log(`[WEBSOCKET] ESP32 ngắt kết nối. Thử lại sau 2 giây...`);
        if (robotStatus.status !== 'OFFLINE') {
            addEventLog("❌ MẤT KẾT NỐI VỚI AGV ESP32", "error");
        }
        robotStatus.status = 'OFFLINE';
        robotStatus.battery = 0;
        robotStatus.f_rail = 0;
        robotStatus.b_rail = 0;
        if (global.broadcastToClients) {
            global.broadcastToClients(robotStatus);
        }
        if (!reconnectInterval) {
            reconnectInterval = setInterval(connectEspWS, 2000);
        }
    });
}
connectEspWS();

let eventLogs = [];
let adminLock = false;

function addEventLog(msg, type) {
    eventLogs.unshift({ time: Date.now(), msg, type });
    if (eventLogs.length > 100) eventLogs.pop();
    if (global.broadcastToClients) {
        global.broadcastToClients({ eventLogs });
    }
}

// API nhận lệnh điều hướng phát ra từ nút bấm hoặc lộ trình trên Web Dashboard
app.post('/api/command', checkAuth, (req, res) => {
    let command = "";
    if (typeof req.body === 'string') {
        command = req.body;
    } else if (req.body.command) {
        command = req.body.command;
    } else {
        command = Object.keys(req.body)[0] || "";
    }

    if (command) {
        if (command === 'ADMIN_RESET') {
            addEventLog("Admin đã kích hoạt Khởi động lại hệ thống (Reset AGV)", "warn");
            sendCommandToESP32("MODE:0");
            sendCommandToESP32("MOVE:STOP");
            return res.send("OK");
        }
        if (command === 'ADMIN_OVERRIDE_ON') {
            adminLock = true;
            addEventLog("Admin đã KHÓA QUYỀN ĐIỀU KHIỂN của User", "warn");
            if (global.broadcastToClients) global.broadcastToClients({ adminLock });
            return res.send("OK");
        }
        if (command === 'ADMIN_OVERRIDE_OFF') {
            adminLock = false;
            addEventLog("Admin đã mở khóa quyền điều khiển", "info");
            if (global.broadcastToClients) global.broadcastToClients({ adminLock });
            return res.send("OK");
        }

        // Kiểm tra quyền ghi đè
        if (adminLock && req.session.role !== 'admin') {
            return res.status(403).json({ error: "Hệ thống đang bị khóa bởi Admin!" });
        }

        pendingCommand = command;
        console.log(`[LỆNH WEB] Đồng bộ hướng chạy AGV -> ${pendingCommand}`);

        // Cập nhật Mode vào RAM server nếu là lệnh chuyển Mode
        if (command.startsWith("MODE:")) {
            robotStatus.mode = parseInt(command.split(":")[1]);
        }

        // ÉP CHỦ ĐỘNG GỬI LỆNH TRỰC TIẾP XUỐNG ESP32 NGAY LẬP TỨC
        sendCommandToESP32(command);

        res.json({ success: true, pending: pendingCommand });
    } else {
        res.status(400).json({ error: "Nội dung điều hướng không hợp lệ" });
    }
});

// API chuyên dụng tiếp nhận cấu hình hệ số PID từ Form Web Front-end
app.post('/api/set-pid', checkAuth, (req, res) => {
    const { kp, ki, kd } = req.body;

    if (kp !== undefined && ki !== undefined && kd !== undefined) {
        pendingCommand = `SET_PID:${parseFloat(kp)},${parseFloat(ki)},${parseFloat(kd)}`;
        console.log(`[CẤU HÌNH PID] Đồng bộ thông số mới từ Web -> ${pendingCommand}`);

        // GỬI LỆNH PID TRỰC TIẾP XUỐNG ESP32
        sendCommandToESP32(pendingCommand);

        res.json({ success: true, pending: pendingCommand });
    } else {
        res.status(400).json({ error: "Dữ liệu cấu hình PID thiếu thông số Kp, Ki hoặc Kd" });
    }
});

// API xuất toàn diện các thông số thời gian thực giúp Web vẽ biểu đồ
app.get('/api/data', checkAuth, async (req, res) => {
    try {
        res.json(robotStatus);
    } catch (e) {
        res.status(500).json({ error: e.message });
    }
});

// API tra cứu lịch sử hành trình sâu để vẽ biểu đồ so sánh thuật toán theo ngày
app.get('/api/history', checkAuth, async (req, res) => {
    const { date } = req.query;
    try {
        const [results] = await pool.query(
            "SELECT status, lock_status, mode, kp, ki, kd, v_l, p_l, v_r, p_r, v_xm, battery, ts FROM agv_logs WHERE DATE(ts) = ? ORDER BY ts DESC",
            [date]
        );
        res.json(results.map(r => ({
            ts: r.ts,
            status: r.status,
            lock: r.lock_status,
            mode: r.mode,
            kp: r.kp, ki: r.ki, kd: r.kd,
            v_l: r.v_l, p_l: r.p_l,
            v_r: r.v_r, p_r: r.p_r,
            v_xm: r.v_xm,
            battery: r.battery
        })));
    } catch (e) {
        res.status(500).send(e.message);
    }
});

// API QUÉT MẠNG LAN TÌM IP CỦA CÁC THIẾT BỊ ESP32
app.get('/api/scan-network', checkAuth, (req, res) => {
    const { exec } = require('child_process');
    const os = require('os');

    // 1. Tìm dải IP mạng LAN hiện tại của máy tính
    let baseIp = '';
    const interfaces = os.networkInterfaces();
    for (let name of Object.keys(interfaces)) {
        for (let iface of interfaces[name]) {
            if (iface.family === 'IPv4' && !iface.internal) {
                const ip = iface.address;
                baseIp = ip.substring(0, ip.lastIndexOf('.')); // VD: 192.168.1
                break;
            }
        }
        if (baseIp) break;
    }

    if (!baseIp) {
        return runArp(); // Nếu không lấy được IP, cứ chạy thẳng arp
    }

    // 2. Ép gửi gói tin Ping tới toàn bộ 254 IP trong dải mạng
    // Việc này đánh thức các thiết bị (như Điện thoại, ESP32) báo danh về PC
    const pingCmd = process.platform === 'win32'
        ? `for /L %i in (1,1,254) do start /b ping ${baseIp}.%i -n 1 -w 200 > nul`
        : `for i in {1..254}; do ping -c 1 -W 1 ${baseIp}.$i & done`;

    exec(pingCmd, () => {
        // Chờ 2 giây để các thiết bị kịp phản hồi và PC ghi vào ARP Cache
        setTimeout(runArp, 2000);
    });

    // 3. Quét bảng ARP và lọc thiết bị
    function runArp() {
        exec('arp -a', async (err, stdout, stderr) => {
            if (err) {
                console.error('[SCAN LỖI] Lỗi lệnh arp:', err.message);
                return res.status(500).json({ error: 'Không thể quét mạng' });
            }

            const lines = stdout.split('\n');
            const rawDevices = [];

            lines.forEach(line => {
                const match = line.trim().match(/^(\d+\.\d+\.\d+\.\d+)\s+([a-f0-9\-]+)/i);
                if (match) {
                    const ip = match[1];
                    const mac = match[2];
                    if (ip !== '255.255.255.255' && !ip.startsWith('224.') && !ip.startsWith('239.')) {
                        rawDevices.push({ ip, mac, type: 'N/A' });
                    }
                }
            });

            // Lọc và lấy tên thiết bị
            const activeDevices = [];
            const espressifMacs = [
                '24-0a-c4', '24-6f-28', '30-ae-a4', '3c-71-bf', '48-27-e2', '48-3f-da',
                '54-5a-a6', '84-0d-8e', '84-cc-a8', '84-f3-eb', '94-3c-c6', 'a0-20-a6',
                'a4-cf-12', 'b4-e6-2d', 'c4-4f-33', 'cc-50-e3', 'd8-a0-1d', 'e8-68-e7',
                'e8-db-84', 'ec-fa-bc', '10-97-bd', '14-2b-2f', '1c-9d-c2', '24-dc-c3',
                '28-6d-97', '34-86-5d', '34-94-54', '4c-11-ae', '4c-75-25', '5c-cf-7f',
                '60-01-94', '68-c6-3a', '7c-df-a1', '80-7d-3a', '90-97-d5', 'a4-e5-7c',
                'ac-67-b2', 'b4-8a-0a', 'bc-dd-c2', 'c0-49-ef', 'c8-c9-a3', 'cc-db-a7',
                'd4-f9-8d', 'dc-4f-22', 'e0-98-06', 'ea-11-cc', 'fc-f5-c4'
            ];

            await Promise.all(rawDevices.map(dev => {
                return new Promise(resolve => {
                    const checkCmd = process.platform === 'win32'
                        ? `ping -a -n 1 -w 200 ${dev.ip}`
                        : `ping -c 1 -W 1 ${dev.ip}`;
                    exec(checkCmd, (e, out) => {
                        if (!e && (out.includes('TTL=') || out.includes('ttl='))) {
                            let deviceName = "Thiết bị không xác định";

                            const macPrefix = dev.mac.toLowerCase().substring(0, 8);
                            if (espressifMacs.includes(macPrefix)) {
                                deviceName = "Mạch ESP32 / ESP8266";
                            } else {
                                const hostnameMatch = out.match(/Pinging\s+([^\s]+)\s+\[/i);
                                if (hostnameMatch && hostnameMatch[1] && hostnameMatch[1] !== dev.ip) {
                                    deviceName = hostnameMatch[1];
                                } else if (dev.ip.endsWith('.1')) {
                                    deviceName = "Modem / Router WiFi";
                                }
                            }
                            dev.name = deviceName;
                            activeDevices.push(dev);
                        }
                        resolve();
                    });
                });
            }));

            res.json({ success: true, devices: activeDevices });
        });
    }
});

// ==========================================
// 5. API CẤU HÌNH ESP IP ĐỘNG
// ==========================================
app.get('/api/get-esp-ip', checkAuth, (req, res) => {
    res.json({ success: true, ip: ESP32_IP });
});

app.post('/api/set-esp-ip', checkAuth, (req, res) => {
    const newIp = req.body.ip || req.body;
    if (newIp && typeof newIp === 'string') {
        ESP32_IP = newIp.trim();
        console.log(`[CẤU HÌNH] Đã cập nhật ESP32 IP thành: ${ESP32_IP}`);
        connectEspWS(); // Kết nối lại WebSocket tới IP mới
        res.json({ success: true, ip: ESP32_IP });
    } else {
        res.status(400).json({ error: "Dữ liệu IP không hợp lệ" });
    }
});

// Lịch sử cập nhật hệ thống phần mềm qua OTA
app.get('/api/update-history', checkAuth, async (req, res) => {
    try {
        const [rows] = await pool.query("SELECT version, update_at FROM update_history ORDER BY update_at DESC");
        res.json(rows);
    } catch (e) {
        res.json([{ version: "v1.0.1 - Chạy thực nghiệm nhà nấm", update_at: new Date() }]);
    }
});

app.post('/api/log-update', checkAuth, async (req, res) => {
    const { version } = req.body;
    try {
        await pool.query("INSERT INTO update_history (version) VALUES (?)", [version || '1.0.x']);
        res.json({ success: true });
    } catch (e) {
        res.status(500).json({ error: e.message });
    }
});

// Lấy thông báo cảnh báo tức thời từ nhà nấm
app.get('/api/notifications', checkAuth, (req, res) => {
    res.json({ message: latestNotification });
});

// Trang mặc định điều phối luồng
app.get('/', (req, res) => {
    if (req.session.isLoggedIn) res.redirect('/gateway');
    else res.redirect('/login');
});

// ==========================================
// 6. QUẢN LÝ NGƯỜI DÙNG (CHỈ ADMIN)
// ==========================================
app.get('/api/users/me', checkAuth, (req, res) => {
    res.json({ username: req.session.username, role: req.session.role });
});

app.get('/api/users', checkAdmin, async (req, res) => {
    try {
        const [rows] = await pool.query("SELECT id, username, role, status, last_login, created_at FROM users");
        const usersWithStatus = rows.map(u => ({
            ...u,
            isOnline: activeSessions.has(u.username)
        }));
        res.json(usersWithStatus);
    } catch (e) {
        res.status(500).json({ error: e.message });
    }
});

app.post('/api/users', checkAdmin, async (req, res) => {
    const { username, password, role } = req.body;
    if (!username || !password) return res.status(400).json({ error: "Thiếu thông tin" });
    try {
        await pool.query("INSERT INTO users (username, password_hash, role) VALUES (?, ?, ?)",
            [username, hashPassword(password), role || 'user']);
        res.json({ success: true });
    } catch (e) {
        if (e.code === 'ER_DUP_ENTRY') res.status(400).json({ error: "Tên đăng nhập đã tồn tại!" });
        else res.status(500).json({ error: e.message });
    }
});

app.put('/api/users/:id/status', checkAdmin, async (req, res) => {
    const { id } = req.params;
    const { status } = req.body; // 'active' or 'locked'
    if (req.session.userId == id) return res.status(400).json({ error: "Không thể khóa chính mình!" });
    try {
        await pool.query("UPDATE users SET status = ? WHERE id = ?", [status, id]);
        res.json({ success: true });
    } catch (e) { res.status(500).json({ error: e.message }); }
});

app.delete('/api/users/:id', checkAdmin, async (req, res) => {
    const { id } = req.params;
    if (req.session.userId == id) return res.status(400).json({ error: "Không thể xóa chính mình!" });
    try {
        await pool.query("DELETE FROM users WHERE id = ?", [id]);
        res.json({ success: true });
    } catch (e) { res.status(500).json({ error: e.message }); }
});

// KHỞI CHẠY SERVER TRÊN TOÀN MẠNG CỤC BỘ LUỐNG NẤM
const PORT = 3000;
const server = app.listen(PORT, '0.0.0.0', () => {
    console.log(`====================================================`);
    console.log(` CENTRAL SERVER AGV RUNNING AT: http://localhost:${PORT}`);
    console.log(` Địa chỉ mạng phòng Lab: http://10.253.61.6:${PORT}`);
    console.log(` Tác giả luận văn: Nguyễn Xuân Tùng - ĐH Nông Lâm`);
    console.log(`====================================================`);
});

const wss = new WebSocket.Server({ server, path: "/ws" });

let chatHistory = []; // { id, user, text, time, seenBy: [] }

wss.on('connection', (ws, req) => {
    // Gửi dữ liệu lần đầu tiên bao gồm cả chatHistory
    ws.send(JSON.stringify(Object.assign({}, robotStatus, { eventLogs, adminLock, chatHistory })));

    ws.on('message', (message) => {
        try {
            const data = JSON.parse(message);
            if (data.chatMessage && data.user) {
                const newMsg = {
                    id: Date.now().toString(),
                    user: data.user,
                    text: data.chatMessage,
                    time: Date.now(),
                    seenBy: []
                };
                chatHistory.push(newMsg);
                if (chatHistory.length > 50) chatHistory.shift();

                // Broadcast tin nhắn mới cho tất cả
                global.broadcastToClients({ chatHistory });
            }
            if (data.chatSeen && data.user) {
                let updated = false;
                chatHistory.forEach(msg => {
                    if (msg.user !== data.user && !msg.seenBy.includes(data.user)) {
                        msg.seenBy.push(data.user);
                        updated = true;
                    }
                });
                if (updated) {
                    global.broadcastToClients({ chatHistory });
                }
            }
        } catch (e) {
            console.error("WS Message Error:", e);
        }
    });
});

global.broadcastToClients = function (dataObj) {
    const msg = JSON.stringify(dataObj);
    wss.clients.forEach(client => {
        if (client.readyState === WebSocket.OPEN) {
            client.send(msg);
        }
    });
};