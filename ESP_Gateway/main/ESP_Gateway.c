#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/semphr.h"
#include "esp_wifi.h"
#include "esp_http_server.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "nvs_flash.h"
#include "driver/uart.h"
#include "driver/i2c_master.h"

static const char *TAG = "GATEWAY_API";

// ==========================================
// CẤU HÌNH PHẦN CỨNG
// ==========================================
#define UART_PORT       UART_NUM_1
#define TX_PIN          17
#define RX_PIN          16
#define BUFF_SIZE       1024

#define WIFI_SSID       "HONOR GT" 
#define WIFI_PASS       "12345678"

#define I2C_SDA_PIN     21
#define I2C_SCL_PIN     22
#define LCD_ADDR        0x27 // Có thể là 0x3F nếu mạch I2C loại khác

// ==========================================
// BIẾN TOÀN CỤC & MUTEX
// ==========================================
char last_robot_json[512] = "{\"status\":\"stop\",\"lock\":\"locked\",\"mode\":0,\"kp\":1.8,\"ki\":0.12,\"kd\":0.04,\"v_l\":0.0,\"p_l\":0,\"v_r\":0.0,\"p_r\":0,\"v_xm\":0.0,\"yaw\":0.0,\"tg_p\":255,\"ls\":0,\"f_rail\":0,\"b_rail\":0,\"bat_v\":0.0,\"bat_p\":0}";

// Struct để lưu dữ liệu hiển thị lên LCD
typedef struct {
    char status[16];
    char lock[16];
    int mode;
    float v_l, v_r, yaw;
    int bat_p;
    float bat_v;
    int ls, f_rail, b_rail;
    int p_l, p_r;
} gw_data_t;

gw_data_t robot_data = {"stop", "locked", 0, 0.0, 0.0, 0.0, 0, 0.0, 0, 0, 0};
SemaphoreHandle_t xDataMutex;

// HTTP Server Handle toàn cục
httpd_handle_t server = NULL;

// ==========================================
// MINI DRIVER LCD 2004A (I2C) - CHUẨN CÔNG NGHIỆP
// ==========================================
i2c_master_dev_handle_t lcd_handle;

// Hàm gửi 1 nửa byte (Dùng để ép LCD khởi động)
void lcd_send_raw(uint8_t nibble) {
    uint8_t data_t[2];
    data_t[0] = nibble | 0x0C;  // en=1, rs=0, đèn nền=1
    data_t[1] = nibble | 0x08;  // en=0, rs=0, đèn nền=1
    i2c_master_transmit(lcd_handle, data_t, 2, -1);
}

void lcd_send_cmd(char cmd) {
    char data_u = (cmd & 0xf0);
    char data_l = ((cmd << 4) & 0xf0);
    uint8_t data_t[4];
    data_t[0] = data_u | 0x0C;  // en=1, rs=0
    data_t[1] = data_u | 0x08;  // en=0, rs=0
    data_t[2] = data_l | 0x0C;  // en=1, rs=0
    data_t[3] = data_l | 0x08;  // en=0, rs=0
    i2c_master_transmit(lcd_handle, data_t, 4, -1);
}

void lcd_send_data(char data) {
    char data_u = (data & 0xf0);
    char data_l = ((data << 4) & 0xf0);
    uint8_t data_t[4];
    data_t[0] = data_u | 0x0D;  // en=1, rs=1
    data_t[1] = data_u | 0x09;  // en=0, rs=1
    data_t[2] = data_l | 0x0D;  // en=1, rs=1
    data_t[3] = data_l | 0x09;  // en=0, rs=1
    i2c_master_transmit(lcd_handle, data_t, 4, -1);
}

// 🛠️ THUẬT TOÁN KHỞI TẠO ÉP CHUẨN 4-BIT
void lcd_init() {
    vTaskDelay(pdMS_TO_TICKS(50)); // Chờ mạch LCD ổn định điện áp
    
    // Gửi đúng 1 nhịp (Nửa byte) để mồi
    lcd_send_raw(0x30); vTaskDelay(pdMS_TO_TICKS(5));
    lcd_send_raw(0x30); vTaskDelay(pdMS_TO_TICKS(1));
    lcd_send_raw(0x30); vTaskDelay(pdMS_TO_TICKS(1));
    
    // Ép chuyển sang 4-bit
    lcd_send_raw(0x20); vTaskDelay(pdMS_TO_TICKS(1)); 

    // Bắt đầu cấu hình bình thường
    lcd_send_cmd(0x28); vTaskDelay(pdMS_TO_TICKS(1)); // 4-bit mode, 2 lines, font 5x8
    lcd_send_cmd(0x08); vTaskDelay(pdMS_TO_TICKS(1)); // Tắt hiển thị
    lcd_send_cmd(0x01); vTaskDelay(pdMS_TO_TICKS(2)); // Xóa trắng màn hình
    lcd_send_cmd(0x06); vTaskDelay(pdMS_TO_TICKS(1)); // Con trỏ tự tiến
    lcd_send_cmd(0x0C); vTaskDelay(pdMS_TO_TICKS(1)); // Bật hiển thị, giấu nháy con trỏ
}

void lcd_put_cur(int row, int col) {
    switch(row) {
        case 0: col |= 0x80; break;
        case 1: col |= 0xC0; break;
        case 2: col |= 0x94; break;
        case 3: col |= 0xD4; break;
    }
    lcd_send_cmd(col);
}

void lcd_send_string(char *str) {
    while (*str) lcd_send_data(*str++);
}
// ==========================================
// CÁC HÀM API WEB SERVER
// ==========================================
void set_cors_headers(httpd_req_t *req) {
    httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
    httpd_resp_set_hdr(req, "Access-Control-Allow-Methods", "GET, POST, OPTIONS");
    httpd_resp_set_hdr(req, "Access-Control-Allow-Headers", "Content-Type");
}

esp_err_t api_options_handler(httpd_req_t *req) {
    set_cors_headers(req);
    httpd_resp_send(req, NULL, 0);
    return ESP_OK;
}

esp_err_t get_data_handler(httpd_req_t *req) {
    set_cors_headers(req);
    httpd_resp_set_type(req, "application/json");
    
    xSemaphoreTake(xDataMutex, portMAX_DELAY);
    httpd_resp_send(req, last_robot_json, strlen(last_robot_json));
    xSemaphoreGive(xDataMutex);
    return ESP_OK;
}

// WebSocket Handler
esp_err_t ws_handler(httpd_req_t *req) {
    if (req->method == HTTP_GET) {
        ESP_LOGI(TAG, "New WebSocket connection opened");
        return ESP_OK;
    }
    return ESP_OK;
}

esp_err_t post_command_handler(httpd_req_t *req) {
    set_cors_headers(req);
    char buf[128];
    
    int len = req->content_len;
    if (len >= sizeof(buf)) len = sizeof(buf) - 1;

    int ret = httpd_req_recv(req, buf, len);
    if (ret <= 0) return ESP_FAIL;
    buf[ret] = '\0';
    
   ESP_LOGI(TAG, "=========================================");
    ESP_LOGI(TAG, "=> NHAN LENH TU WEB: %s", buf);
    
    uart_write_bytes(UART_PORT, buf, ret);
    uart_write_bytes(UART_PORT, "\n", 1);
    
    ESP_LOGI(TAG, "=> DA FORWARD LENH XUONG ROBOT CORE!");
    ESP_LOGI(TAG, "=========================================");
    httpd_resp_send(req, "CMD_OK", 6);
    return ESP_OK;
}

esp_err_t post_ota_handler(httpd_req_t *req) {
    set_cors_headers(req);
    char ota_buff[BUFF_SIZE];
    int data_read = 0;
    int remaining = req->content_len;
    
    esp_ota_handle_t update_handle = 0;
    const esp_partition_t *update_partition = esp_ota_get_next_update_partition(NULL);
    
    if (update_partition == NULL) return ESP_FAIL;
    if (esp_ota_begin(update_partition, OTA_SIZE_UNKNOWN, &update_handle) != ESP_OK) return ESP_FAIL;

    while (remaining > 0) {
        data_read = httpd_req_recv(req, ota_buff, (remaining > BUFF_SIZE) ? BUFF_SIZE : remaining);
        if (data_read <= 0) {
            if (data_read == HTTPD_SOCK_ERR_TIMEOUT) continue;
            esp_ota_end(update_handle);
            return ESP_FAIL;
        }
        esp_ota_write(update_handle, (const void *)ota_buff, data_read);
        remaining -= data_read;
    }

    if (esp_ota_end(update_handle) == ESP_OK && esp_ota_set_boot_partition(update_partition) == ESP_OK) {
        httpd_resp_send(req, "OTA_OK", 6);
        vTaskDelay(pdMS_TO_TICKS(1000));
        esp_restart();
    } else {
        httpd_resp_send_err(req, HTTPD_500_INTERNAL_SERVER_ERROR, "OTA Flash Failed");
    }
    return ESP_OK;
}

// ==========================================
// TASK ĐỌC UART TỪ ROBOT VÀ CẬP NHẬT BIẾN
// ==========================================
void task_uart_rx(void *pv) {
    uint8_t rx_buf[128];
    char local_json_copy[512];
    static char line_buf[512]; 
    static int line_pos = 0;
    char status[16], lock[16];
    int mode, p_l, p_r, tg_p, ls, f_rail, b_rail, bat_p;
    float kp, ki, kd, v_l, v_r, v_xm, yaw, bat_v;

    while (1) {
        int len = uart_read_bytes(UART_PORT, rx_buf, 127, pdMS_TO_TICKS(50));
        if (len > 0) {
            for (int i = 0; i < len; i++) {
                if (rx_buf[i] == '\n' || rx_buf[i] == '\r') {
                    if (line_pos > 0) {
                        line_buf[line_pos] = '\0';
                        char *d_start = strstr(line_buf, "DATA|");
                        if (d_start) {
                            int parsed = sscanf(d_start, 
                                "DATA|STATUS:%15[^|]|LOCK:%15[^|]|MODE:%d|PID:%f,%f,%f|V_L:%f|P_L:%d|V_R:%f|P_R:%d|V_XM:%f|YAW:%f|TG_P:%d|LS:%d|F_RAIL:%d|B_RAIL:%d|BAT_V:%f|BAT_P:%d",
                                status, lock, &mode, &kp, &ki, &kd, &v_l, &p_l, &v_r, &p_r, &v_xm, &yaw, &tg_p, &ls, &f_rail, &b_rail, &bat_v, &bat_p);
                            
                            if (parsed == 18) {
                                xSemaphoreTake(xDataMutex, portMAX_DELAY);
                                // Cập nhật chuỗi JSON cho Web an toàn hơn với snprintf
                                snprintf(last_robot_json, sizeof(last_robot_json),
                                    "{\"status\":\"%s\",\"lock\":\"%s\",\"mode\":%d,\"kp\":%.2f,\"ki\":%.2f,\"kd\":%.2f,\"v_l\":%.1f,\"p_l\":%d,\"v_r\":%.1f,\"p_r\":%d,\"v_xm\":%.1f,\"yaw\":%.1f,\"tg_p\":%d,\"ls\":%d,\"f_rail\":%d,\"b_rail\":%d,\"bat_v\":%.1f,\"bat_p\":%d}", 
                                    status, lock, mode, kp, ki, kd, v_l, p_l, v_r, p_r, v_xm, yaw, tg_p, ls, f_rail, b_rail, bat_v, bat_p);
                                strcpy(local_json_copy, last_robot_json);
                                
                                // Cập nhật struct cho LCD
                                strcpy(robot_data.status, status);
                                strcpy(robot_data.lock, lock);
                                robot_data.mode = mode;
                                robot_data.v_l = v_l;
                                robot_data.v_r = v_r;
                                robot_data.yaw = yaw;
                                robot_data.bat_v = bat_v;
                                robot_data.bat_p = bat_p;
                                robot_data.ls = ls;
                                robot_data.f_rail = f_rail;
                                robot_data.b_rail = b_rail;
                                robot_data.p_l = p_l; 
                                robot_data.p_r = p_r;
                                xSemaphoreGive(xDataMutex);

                                // PUSH JSON cho tất cả các Client qua WebSocket
                                if (server != NULL) {
                                    size_t client_fds_len = 7; // max_open_sockets
                                    int client_fds[7];
                                    if (httpd_get_client_list(server, &client_fds_len, client_fds) == ESP_OK) {
                                        for (int j = 0; j < client_fds_len; j++) {
                                            if (httpd_ws_get_fd_info(server, client_fds[j]) == HTTPD_WS_CLIENT_WEBSOCKET) {
                                                httpd_ws_frame_t ws_pkt;
                                                memset(&ws_pkt, 0, sizeof(httpd_ws_frame_t));
                                                ws_pkt.payload = (uint8_t*)local_json_copy;
                                                ws_pkt.len = strlen(local_json_copy);
                                                ws_pkt.type = HTTPD_WS_TYPE_TEXT;
                                                httpd_ws_send_frame_async(server, client_fds[j], &ws_pkt);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        line_pos = 0;
                    }
                } else {
                    if (line_pos < 511) line_buf[line_pos++] = rx_buf[i];
                }
            }
        }
        vTaskDelay(pdMS_TO_TICKS(10));
    }
}

// ==========================================
// TASK HIỂN THỊ LCD 2004A
// ==========================================
void task_lcd(void *pv) {
    lcd_init();
    char line[40]; // 🛠️ FIX: Tăng kích thước bộ đệm lên 40 byte để xông xênh

    while (1) {
        xSemaphoreTake(xDataMutex, portMAX_DELAY);
        gw_data_t d = robot_data; // Copy dữ liệu để nhả Mutex nhanh
        xSemaphoreGive(xDataMutex);

        // Dùng snprintf để ép chuẩn số byte, chống tràn bộ nhớ tuyệt đối
        snprintf(line, sizeof(line), "BAT:%02d%% %4.1fV M:%d   ", d.bat_p, d.bat_v, d.mode);
        lcd_put_cur(0, 0); lcd_send_string(line);

        snprintf(line, sizeof(line), "VL:%-5.1f  VR:%-5.1f  ", d.v_l, d.v_r);
        lcd_put_cur(1, 0); lcd_send_string(line);

        // 🛠️ FIX: Thêm .8 và .6 để ép compiler hiểu biến này chỉ dài tối đa 8 và 6 ký tự
        snprintf(line, sizeof(line), "ST:%-8.8s %-6.6s ", d.status, d.lock);
        lcd_put_cur(2, 0); lcd_send_string(line);

        char temp_str[30]; 
        snprintf(temp_str, sizeof(temp_str), "P:%d,%d Y:%.1f", abs(d.p_l), abs(d.p_r), d.yaw);
        snprintf(line, sizeof(line), "%-20.20s", temp_str); // Ép chuẩn 20 ký tự chống rác
        lcd_put_cur(3, 0); lcd_send_string(line); // In biến line ra màn hình
        
        vTaskDelay(pdMS_TO_TICKS(500)); // Refresh màn hình 2 lần/giây
    }
}
// ==========================================
// KHỞI TẠO WIFI VÀ I2C
// ==========================================
// Handler tự động kết nối lại WiFi khi rớt mạng
static void wifi_event_handler(void* arg, esp_event_base_t event_base, int32_t event_id, void* event_data) {
    if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_START) {
        esp_wifi_connect();
    } else if (event_base == WIFI_EVENT && event_id == WIFI_EVENT_STA_DISCONNECTED) {
        ESP_LOGW(TAG, "Mat ket noi WiFi! Dang thu ket noi lai...");
        vTaskDelay(pdMS_TO_TICKS(2000));
        esp_wifi_connect();
    } else if (event_base == IP_EVENT && event_id == IP_EVENT_STA_GOT_IP) {
        ip_event_got_ip_t* event = (ip_event_got_ip_t*) event_data;
        ESP_LOGI(TAG, "Da ket noi WiFi. IP: " IPSTR, IP2STR(&event->ip_info.ip));
    }
}

void wifi_init_sta() {
    esp_netif_init();
    esp_event_loop_create_default();
    esp_netif_create_default_wifi_sta();

    // Đăng ký Event Handler để tự động Reconnect
    esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID, &wifi_event_handler, NULL, NULL);
    esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP, &wifi_event_handler, NULL, NULL);

    wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
    esp_wifi_init(&cfg);
    wifi_config_t wifi_config = {
        .sta = { .ssid = WIFI_SSID, .password = WIFI_PASS }
    };
    esp_wifi_set_mode(WIFI_MODE_STA);
    esp_wifi_set_config(WIFI_IF_STA, &wifi_config);
    esp_wifi_start();
    esp_wifi_set_ps(WIFI_PS_NONE);
}

void i2c_init_gateway() {
    i2c_master_bus_config_t i2c_bus = {
        .clk_source = I2C_CLK_SRC_DEFAULT,
        .i2c_port = 0,
        .scl_io_num = I2C_SCL_PIN,
        .sda_io_num = I2C_SDA_PIN,
        .flags.enable_internal_pullup = true
    };
    i2c_master_bus_handle_t bus_handle;
    i2c_new_master_bus(&i2c_bus, &bus_handle);

    i2c_device_config_t dev_cfg = {
        .device_address = LCD_ADDR,
        .scl_speed_hz = 50000
    };
    i2c_master_bus_add_device(bus_handle, &dev_cfg, &lcd_handle);
}

// ==========================================
// HÀM MAIN
// ==========================================
void app_main(void) {
    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        nvs_flash_erase(); nvs_flash_init();
    }
    
    wifi_init_sta();
    i2c_init_gateway(); // Khởi tạo I2C cho LCD
    
    xDataMutex = xSemaphoreCreateMutex();

    uart_config_t u_cfg = {.baud_rate = 115200, .data_bits = UART_DATA_8_BITS, .parity = UART_PARITY_DISABLE, .stop_bits = UART_STOP_BITS_1};
    uart_param_config(UART_PORT, &u_cfg);
    uart_set_pin(UART_PORT, TX_PIN, RX_PIN, -1, -1);
    uart_driver_install(UART_PORT, 512, 0, 0, NULL, 0);

    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.lru_purge_enable = true;
    config.max_open_sockets = 7;

    if (httpd_start(&server, &config) == ESP_OK) {
        httpd_uri_t uri_data    = { .uri = "/api/data",    .method = HTTP_GET,     .handler = get_data_handler };
        httpd_uri_t uri_ws      = { .uri = "/api/ws",      .method = HTTP_GET,     .handler = ws_handler, .is_websocket = true };
        httpd_uri_t uri_cmd     = { .uri = "/api/command", .method = HTTP_POST,    .handler = post_command_handler };
        httpd_uri_t uri_cmd_opt = { .uri = "/api/command", .method = HTTP_OPTIONS, .handler = api_options_handler }; 
        httpd_uri_t uri_ota     = { .uri = "/api/update",  .method = HTTP_POST,    .handler = post_ota_handler };
        httpd_uri_t uri_ota_opt = { .uri = "/api/update",  .method = HTTP_OPTIONS, .handler = api_options_handler }; 
        
        httpd_register_uri_handler(server, &uri_data);
        httpd_register_uri_handler(server, &uri_ws);
        httpd_register_uri_handler(server, &uri_cmd);
        httpd_register_uri_handler(server, &uri_cmd_opt);
        httpd_register_uri_handler(server, &uri_ota);
        httpd_register_uri_handler(server, &uri_ota_opt);
    }
    
    // Tạo 2 Task song song
    xTaskCreatePinnedToCore(task_uart_rx, "u_rx", 4096, NULL, 5, NULL, 0);
    xTaskCreatePinnedToCore(task_lcd, "lcd_tsk", 4096, NULL, 3, NULL, 1);
}