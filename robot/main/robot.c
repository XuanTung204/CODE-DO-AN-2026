#include "driver/adc.h"
#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/mcpwm_prelude.h"
#include "driver/uart.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"
#include "nvs_flash.h"
#include "rom/ets_sys.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>


static const char *TAG = "ROBOT_CORE";

// ==========================================
// CẤU HÌNH CHẾ ĐỘ TEST (BỎ QUA CẢM BIẾN)
// ==========================================
// Đổi giá trị này thành 1 nếu bạn rút toàn bộ cảm biến ra và muốn xe vẫn chạy
// được để test code. Đổi lại thành 0 khi cắm cảm biến thực tế.
#define IGNORE_SENSORS 1

// ==========================================
// 1. CẤU HÌNH PINOUT & THÔNG SỐ VẬT LÝ
// ==========================================
#define L_RPWM_GPIO 18
#define L_LPWM_GPIO 19
#define R_RPWM_GPIO 25
#define R_LPWM_GPIO 26

// 🛠️ HỆ THỐNG NÚT BẤM & ĐÈN BÁO TRẠNG THÁI
#define BTN_UNLOCK_GPIO 4   // Nút Xanh: MỞ KHÓA
#define BTN_LOCK_GPIO 5     // Nút Đỏ: KHÓA AN TOÀN
#define RELAY_GREEN_GPIO 13 // Relay Đèn Xanh (Active High)
#define RELAY_RED_GPIO 12   // Relay Đèn Đỏ (Active High)

// 🛠️ CẢM BIẾN TIỆM CẬN ENCODER
#define PROX_L_GPIO 27
#define PROX_R_GPIO 33

// 🛠️ HỆ THỐNG AN TOÀN & ĐIỀU HƯỚNG
#define OBS_FRONT_GPIO 32  // Tiệm cận cản MŨI XE
#define OBS_BACK_GPIO 23   // Tiệm cận cản ĐUÔI XE
#define RAIL_FRONT_GPIO 14 // Tiệm cận dò ray MŨI XE
#define RAIL_BACK_GPIO 15  // Tiệm cận dò ray ĐUÔI XE

#define I2C_SDA_GPIO 21
#define I2C_SCL_GPIO 22
#define UART_TX_GPIO 17
#define UART_RX_GPIO 16
#define BATTERY_ADC_CHANNEL ADC1_CHANNEL_6 // Chân GPIO 34

#define MPU6050_ADDR 0x68
const int TIME_STEP_MS = 50;
const int PWM_PERIOD = 255;

const float WHEEL_DIAMETER_CM = 11.8;
const float TEETH_COUNT = 18.0;
#define DIST_PER_PULSE 2.0595

typedef enum {
  STATE_STOP,
  STATE_STRAIGHT,
  STATE_BACK,
  STATE_PRE_TURN,
  STATE_TURN
} robot_state_t;

typedef struct {
  int action_type;
  float value;
} route_step_t;

#define MAX_ROUTE_STEPS 15

typedef struct {
  int mode;
  int target_pwm_raw;
  float target_speed_cms;
  float yaw_target;
  float yaw_current;
  float absolute_yaw;
  robot_state_t state;
  bool is_locked;

  bool mode3_use_pid;
  bool route_loop;

  float target_distance_cm;
  volatile uint32_t pulses_l;
  volatile uint32_t pulses_r;

  float kp, ki, kd;
  float integral_l, integral_r;
  float prev_err_l, prev_err_r;

  int current_pwm_l;
  int current_pwm_r;

  volatile float real_speed_l;
  volatile float real_speed_r;
  volatile int64_t last_time_l;
  volatile int64_t last_time_r;
  float real_speed_v;
} robot_data_t;

// Khai báo prototype
void set_motors(int pL, int pR);
void execute_route_step(int idx);
void reset_robot_state_internal(void);
void process_command(char *cmd_str);
void update_status_lights(void);

// Biến toàn cục
robot_data_t robot = {.mode = 0,
                      .target_pwm_raw = 255,
                      .target_speed_cms = 20.0,
                      .yaw_target = 0,
                      .yaw_current = 0,
                      .absolute_yaw = 0,
                      .state = STATE_STOP,
                      .is_locked = true,
                      .target_distance_cm = 0,
                      .pulses_l = 0,
                      .pulses_r = 0,
                      .mode3_use_pid = true,
                      .route_loop = false,
                      .kp = 3.0,
                      .ki = 3.0,
                      .kd = 0.0,
                      .current_pwm_l = 0,
                      .current_pwm_r = 0,
                      .real_speed_l = 0.0,
                      .real_speed_r = 0.0,
                      .real_speed_v = 0.0,
                      .last_time_l = 0,
                      .last_time_r = 0};

route_step_t robot_route[MAX_ROUTE_STEPS];
int route_size = 0;
int current_route_idx = -1;
bool is_route_running = false;

volatile uint32_t dt_us_l = 0;
volatile uint32_t dt_us_r = 0;

SemaphoreHandle_t xMutex;
mcpwm_cmpr_handle_t cmpr_l_f, cmpr_l_r, cmpr_r_f, cmpr_r_r;
i2c_master_dev_handle_t mpu_h;
float gyro_z_offset = 0;

// ==========================================
// ĐỒNG BỘ ĐÈN TRẠNG THÁI
// ==========================================
void update_status_lights() {
  if (robot.is_locked) {
    gpio_set_level(RELAY_RED_GPIO, 1);
    gpio_set_level(RELAY_GREEN_GPIO, 0);
  } else {
    gpio_set_level(RELAY_RED_GPIO, 0);
    gpio_set_level(RELAY_GREEN_GPIO, 1);
  }
}

// ==========================================
// NGẮT ĐỌC XUNG CẢM BIẾN TIỆM CẬN
// ==========================================
static void IRAM_ATTR prox_l_isr_handler(void *arg) {
  int64_t now = esp_timer_get_time();
  int64_t dt_us = now - robot.last_time_l;
  if (dt_us > 10000) {
    dt_us_l = (uint32_t)dt_us;
    robot.last_time_l = now;
    robot.pulses_l++;
  }
}

static void IRAM_ATTR prox_r_isr_handler(void *arg) {
  int64_t now = esp_timer_get_time();
  int64_t dt_us = now - robot.last_time_r;
  if (dt_us > 10000) {
    dt_us_r = (uint32_t)dt_us;
    robot.last_time_r = now;
    robot.pulses_r++;
  }
}

// ==========================================
// ĐỌC ĐIỆN ÁP PIN TỪ MH25V
// ==========================================
float read_battery_voltage() {
  int raw_val = adc1_get_raw(BATTERY_ADC_CHANNEL);
  float voltage = ((float)raw_val / 4095.0) * 3.3 * 5.0; // Tỷ lệ chia áp 5:1
  return voltage;
}

// ==========================================
// CÁC HÀM CƠ BẢN LỘ TRÌNH VÀ NVS
// ==========================================
void execute_route_step(int idx) {
  if (idx < 0 || idx >= route_size) {
    if (robot.route_loop && route_size > 0) {
      idx = 0;
    } else {
      reset_robot_state_internal();
      return;
    }
  }

  current_route_idx = idx;
  robot.pulses_l = 0;
  robot.pulses_r = 0;
  robot.integral_l = 0;
  robot.integral_r = 0;
  robot.prev_err_l = 0;
  robot.prev_err_r = 0;
  int64_t now = esp_timer_get_time();
  robot.last_time_l = now;
  robot.last_time_r = now;

  if (robot_route[idx].action_type == 1) {
    robot.state = STATE_STRAIGHT;
    robot.target_distance_cm = robot_route[idx].value;
  } else if (robot_route[idx].action_type == 2) {
    robot.state = STATE_PRE_TURN;
    robot.yaw_target = robot_route[idx].value;
  } else if (robot_route[idx].action_type == 3) {
    robot.state = STATE_STRAIGHT;
    robot.target_distance_cm = 99999.0; // Đi thẳng chờ Tụt Ray
  } else if (robot_route[idx].action_type == 4) {
    robot.state = STATE_BACK;
    robot.target_distance_cm = robot_route[idx].value;
  } else if (robot_route[idx].action_type == 5) {
    robot.state = STATE_STRAIGHT;
    robot.target_distance_cm = 99999.0; // Đi thẳng chờ Đụng Hành Trình
  } else if (robot_route[idx].action_type == 6) {
    robot.state = STATE_BACK;
    robot.target_distance_cm = 99999.0; // 🛠️ Lùi chờ Tụt Ray (BRAY)
  }
}

void reset_robot_state_internal(void) {
  set_motors(0, 0);
  robot.state = STATE_STOP;
  robot.target_distance_cm = 0;
  robot.yaw_target = 0;
  robot.pulses_l = 0;
  robot.pulses_r = 0;
  robot.integral_l = 0;
  robot.integral_r = 0;
  robot.prev_err_l = 0;
  robot.prev_err_r = 0;
  robot.current_pwm_l = 0;
  robot.current_pwm_r = 0;
  is_route_running = false;
  current_route_idx = -1;
  route_size = 0;
  robot.route_loop = false;
}

void save_config_to_nvs() {
  nvs_handle_t my_handle;
  if (nvs_open("storage", NVS_READWRITE, &my_handle) == ESP_OK) {
    int mode_to_save;
    float kp_to_save, ki_to_save, kd_to_save;

    if (xMutex != NULL) xSemaphoreTake(xMutex, portMAX_DELAY);
    mode_to_save = robot.mode;
    kp_to_save = robot.kp;
    ki_to_save = robot.ki;
    kd_to_save = robot.kd;
    if (xMutex != NULL) xSemaphoreGive(xMutex);

    nvs_set_i32(my_handle, "mode", mode_to_save);
    uint32_t kp_bits, ki_bits, kd_bits;
    memcpy(&kp_bits, &kp_to_save, sizeof(float));
    memcpy(&ki_bits, &ki_to_save, sizeof(float));
    memcpy(&kd_bits, &kd_to_save, sizeof(float));
    nvs_set_u32(my_handle, "kp", kp_bits);
    nvs_set_u32(my_handle, "ki", ki_bits);
    nvs_set_u32(my_handle, "kd", kd_bits);
    nvs_commit(my_handle);
    nvs_close(my_handle);
  }
}

void load_config_from_nvs() {
  nvs_handle_t my_handle;
  if (nvs_open("storage", NVS_READONLY, &my_handle) == ESP_OK) {
    int32_t mode_val = 0;
    if (nvs_get_i32(my_handle, "mode", &mode_val) == ESP_OK) {
      robot.mode = mode_val;
      if (robot.mode != 0)
        robot.is_locked = false;
    }
    uint32_t kp_bits, ki_bits, kd_bits;
    if (nvs_get_u32(my_handle, "kp", &kp_bits) == ESP_OK)
      memcpy(&robot.kp, &kp_bits, sizeof(float));
    if (nvs_get_u32(my_handle, "ki", &ki_bits) == ESP_OK)
      memcpy(&robot.ki, &ki_bits, sizeof(float));
    if (nvs_get_u32(my_handle, "kd", &kd_bits) == ESP_OK)
      memcpy(&robot.kd, &kd_bits, sizeof(float));
    nvs_close(my_handle);
  }
}

// ==========================================
// ĐIỀU KHIỂN MOTOR VÀ GYRO
// ==========================================
void set_motors(int pL, int pR) {
  pR = -pR;
  if (pL >= 0) {
    mcpwm_comparator_set_compare_value(cmpr_l_f, (pL > 255) ? 255 : pL);
    mcpwm_comparator_set_compare_value(cmpr_l_r, 0);
  } else {
    mcpwm_comparator_set_compare_value(cmpr_l_f, 0);
    mcpwm_comparator_set_compare_value(cmpr_l_r,
                                       (abs(pL) > 255) ? 255 : abs(pL));
  }
  if (pR >= 0) {
    mcpwm_comparator_set_compare_value(cmpr_r_f, (pR > 255) ? 255 : pR);
    mcpwm_comparator_set_compare_value(cmpr_r_r, 0);
  } else {
    mcpwm_comparator_set_compare_value(cmpr_r_f, 0);
    mcpwm_comparator_set_compare_value(cmpr_r_r,
                                       (abs(pR) > 255) ? 255 : abs(pR));
  }
}

float read_gyro_z() {
  uint8_t reg = 0x47;
  uint8_t d[2] = {0, 0};
  // 🛠️ Fail-safe: Quá 10ms mà mạch không phản hồi là văng, không treo chip!
  esp_err_t err = i2c_master_transmit_receive(mpu_h, &reg, 1, d, 2, 50);
  if (err == ESP_OK) {
    return (float)((int16_t)((d[0] << 8) | d[1])) / 131.0;
  }
  return 0.0;
}

// ==========================================
// KHỞI TẠO NGOẠI VI
// ==========================================
void init_hardware() {
  // 1. Cấu hình Nút bấm an toàn và 4 Cảm biến dò đường
  gpio_config_t io_conf = {
      .pin_bit_mask = (1ULL << BTN_UNLOCK_GPIO) | (1ULL << BTN_LOCK_GPIO) |
                      (1ULL << OBS_FRONT_GPIO) | (1ULL << OBS_BACK_GPIO) |
                      (1ULL << RAIL_FRONT_GPIO) | (1ULL << RAIL_BACK_GPIO),
      .mode = GPIO_MODE_INPUT,
      .pull_up_en = GPIO_PULLUP_ENABLE,
      .intr_type = GPIO_INTR_DISABLE};
  gpio_config(&io_conf);

  // 1.1 Cấu hình xuất tín hiệu cho Rờ le Đèn
  gpio_config_t relay_conf = {.pin_bit_mask = (1ULL << RELAY_GREEN_GPIO) |
                                              (1ULL << RELAY_RED_GPIO),
                              .mode = GPIO_MODE_OUTPUT,
                              .pull_up_en = GPIO_PULLUP_DISABLE,
                              .pull_down_en = GPIO_PULLDOWN_DISABLE,
                              .intr_type = GPIO_INTR_DISABLE};
  gpio_config(&relay_conf);
  update_status_lights();

  // 2. Cấu hình Encoder
  gpio_config_t prox_conf = {.pin_bit_mask =
                                 (1ULL << PROX_L_GPIO) | (1ULL << PROX_R_GPIO),
                             .mode = GPIO_MODE_INPUT,
                             .pull_up_en = GPIO_PULLUP_ENABLE,
                             .intr_type = GPIO_INTR_NEGEDGE};
  gpio_config(&prox_conf);

  gpio_install_isr_service(0);
  gpio_isr_handler_add(PROX_L_GPIO, prox_l_isr_handler, NULL);
  gpio_isr_handler_add(PROX_R_GPIO, prox_r_isr_handler, NULL);

  i2c_master_bus_config_t i2c_b = {.clk_source = I2C_CLK_SRC_DEFAULT,
                                   .i2c_port = 0,
                                   .scl_io_num = I2C_SCL_GPIO,
                                   .sda_io_num = I2C_SDA_GPIO,
                                   .flags.enable_internal_pullup = true};
  i2c_master_bus_handle_t b_h;
  i2c_new_master_bus(&i2c_b, &b_h);
  i2c_device_config_t d_mpu = {.device_address = MPU6050_ADDR,
                               .scl_speed_hz = 400000};
  i2c_master_bus_add_device(b_h, &d_mpu, &mpu_h);

  uint8_t wk[] = {0x6B, 0x00};
  i2c_master_transmit(mpu_h, wk, 2, 100);

  // 4. Cấu hình ADC
  adc1_config_width(ADC_WIDTH_BIT_12);
  adc1_config_channel_atten(BATTERY_ADC_CHANNEL, ADC_ATTEN_DB_11);

  // 5. Cấu hình PWM
  mcpwm_timer_handle_t tmr;
  mcpwm_timer_config_t t_c = {.group_id = 0,
                              .clk_src = MCPWM_TIMER_CLK_SRC_DEFAULT,
                              .resolution_hz = 1000000,
                              .period_ticks = PWM_PERIOD,
                              .count_mode = MCPWM_TIMER_COUNT_MODE_UP};
  mcpwm_new_timer(&t_c, &tmr);
  mcpwm_oper_handle_t op_l, op_r;
  mcpwm_operator_config_t o_c = {.group_id = 0};
  mcpwm_new_operator(&o_c, &op_l);
  mcpwm_new_operator(&o_c, &op_r);
  mcpwm_operator_connect_timer(op_l, tmr);
  mcpwm_operator_connect_timer(op_r, tmr);

  mcpwm_comparator_config_t c_c = {.flags.update_cmp_on_tez = true};
  mcpwm_new_comparator(op_l, &c_c, &cmpr_l_f);
  mcpwm_new_comparator(op_l, &c_c, &cmpr_l_r);
  mcpwm_new_comparator(op_r, &c_c, &cmpr_r_f);
  mcpwm_new_comparator(op_r, &c_c, &cmpr_r_r);

  mcpwm_gen_handle_t glf, glr, grf, grr;
  mcpwm_generator_config_t g_c;
  g_c.gen_gpio_num = L_RPWM_GPIO;
  mcpwm_new_generator(op_l, &g_c, &glf);
  g_c.gen_gpio_num = L_LPWM_GPIO;
  mcpwm_new_generator(op_l, &g_c, &glr);
  g_c.gen_gpio_num = R_RPWM_GPIO;
  mcpwm_new_generator(op_r, &g_c, &grf);
  g_c.gen_gpio_num = R_LPWM_GPIO;
  mcpwm_new_generator(op_r, &g_c, &grr);

  mcpwm_generator_set_action_on_timer_event(
      glf, MCPWM_GEN_TIMER_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
                                        MCPWM_TIMER_EVENT_EMPTY,
                                        MCPWM_GEN_ACTION_HIGH));
  mcpwm_generator_set_action_on_compare_event(
      glf, MCPWM_GEN_COMPARE_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP, cmpr_l_f,
                                          MCPWM_GEN_ACTION_LOW));
  mcpwm_generator_set_action_on_timer_event(
      glr, MCPWM_GEN_TIMER_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
                                        MCPWM_TIMER_EVENT_EMPTY,
                                        MCPWM_GEN_ACTION_HIGH));
  mcpwm_generator_set_action_on_compare_event(
      glr, MCPWM_GEN_COMPARE_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP, cmpr_l_r,
                                          MCPWM_GEN_ACTION_LOW));
  mcpwm_generator_set_action_on_timer_event(
      grf, MCPWM_GEN_TIMER_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
                                        MCPWM_TIMER_EVENT_EMPTY,
                                        MCPWM_GEN_ACTION_HIGH));
  mcpwm_generator_set_action_on_compare_event(
      grf, MCPWM_GEN_COMPARE_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP, cmpr_r_f,
                                          MCPWM_GEN_ACTION_LOW));
  mcpwm_generator_set_action_on_timer_event(
      grr, MCPWM_GEN_TIMER_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP,
                                        MCPWM_TIMER_EVENT_EMPTY,
                                        MCPWM_GEN_ACTION_HIGH));
  mcpwm_generator_set_action_on_compare_event(
      grr, MCPWM_GEN_COMPARE_EVENT_ACTION(MCPWM_TIMER_DIRECTION_UP, cmpr_r_r,
                                          MCPWM_GEN_ACTION_LOW));

  mcpwm_timer_enable(tmr);
  mcpwm_timer_start_stop(tmr, MCPWM_TIMER_START_NO_STOP);

  // 6. UART
  uart_config_t ur_c = {.baud_rate = 115200,
                        .data_bits = UART_DATA_8_BITS,
                        .parity = UART_PARITY_DISABLE,
                        .stop_bits = UART_STOP_BITS_1,
                        .flow_ctrl = UART_HW_FLOWCTRL_DISABLE};
  uart_param_config(UART_NUM_1, &ur_c);
  uart_set_pin(UART_NUM_1, UART_TX_GPIO, UART_RX_GPIO, -1, -1);
  uart_driver_install(UART_NUM_1, 512, 0, 0, NULL, 0);
}

// ==========================================
// HÀM XỬ LÝ LỆNH TỪ GATEWAY
// ==========================================
void process_command(char *cmd_str) {
  float val1, val2, val3;
  int int_val;
  char *ptr;
  bool need_save = false;

  xSemaphoreTake(xMutex, portMAX_DELAY);

  if ((ptr = strstr(cmd_str, "MODE:"))) {
    if (sscanf(ptr, "MODE:%d", &int_val) == 1 && int_val >= 0 && int_val <= 3) {
      robot.mode = int_val;
      robot.is_locked = (int_val == 0) ? true : false;
      reset_robot_state_internal();
      update_status_lights(); // Web chuyển Mode cũng kéo theo đổi màu đèn
      need_save = true;
    }
  }
  if ((ptr = strstr(cmd_str, "SET_PID:"))) {
    if (sscanf(ptr, "SET_PID:%f,%f,%f", &val1, &val2, &val3) == 3) {
      robot.kp = val1;
      robot.ki = val2;
      robot.kd = val3;
      robot.integral_l = 0;
      robot.integral_r = 0;
      need_save = true;
    }
  }
  if ((ptr = strstr(cmd_str, "SET_PWM:"))) {
    if (sscanf(ptr, "SET_PWM:%d", &int_val) == 1 && int_val >= 0 &&
        int_val <= 255) {
      robot.target_pwm_raw = int_val;
    }
  }
  if ((ptr = strstr(cmd_str, "SET_SPEED:"))) {
    if (sscanf(ptr, "SET_SPEED:%d", &int_val) == 1 && int_val >= 0 &&
        int_val <= 60) {
      robot.target_speed_cms = (float)int_val;
    }
  }
  if ((ptr = strstr(cmd_str, "ROUTE:"))) {
    char *token;
    char *rest = ptr + 6;
    route_size = 0;
    while ((token = strtok_r(rest, "|", &rest)) &&
           route_size < MAX_ROUTE_STEPS) {
      char type_str[8];
      float val_str;
      if (sscanf(token, "%[^,],%f", type_str, &val_str) == 2) {
        if (strcmp(type_str, "T") == 0)
          robot_route[route_size++] =
              (route_step_t){.action_type = 1, .value = val_str};
        else if (strcmp(type_str, "C") == 0)
          robot_route[route_size++] =
              (route_step_t){.action_type = 2, .value = val_str};
        else if (strcmp(type_str, "RAY") == 0)
          robot_route[route_size++] =
              (route_step_t){.action_type = 3, .value = 0.0};
        else if (strcmp(type_str, "L") == 0)
          robot_route[route_size++] =
              (route_step_t){.action_type = 4, .value = val_str};
        else if (strcmp(type_str, "LS") == 0)
          robot_route[route_size++] =
              (route_step_t){.action_type = 5, .value = 0.0};
        else if (strcmp(type_str, "BRAY") == 0)
          robot_route[route_size++] = (route_step_t){
              .action_type = 6, .value = 0.0}; // 🛠️ Dò rớt ray lùi
      }
    }
  }

  if (strstr(cmd_str, "START_ROUTE:PID")) {
    if (robot.mode == 3 && route_size > 0) {
      robot.mode3_use_pid = true;
      is_route_running = true;
      robot.route_loop = false;
      execute_route_step(0);
    }
  }
  if (strstr(cmd_str, "START_ROUTE:NOPID")) {
    if (robot.mode == 3 && route_size > 0) {
      robot.mode3_use_pid = false;
      is_route_running = true;
      robot.route_loop = false;
      execute_route_step(0);
    }
  }
  if (strstr(cmd_str, "START_ROUTE:LOOP_PID")) {
    if (robot.mode == 3 && route_size > 0) {
      robot.mode3_use_pid = true;
      is_route_running = true;
      robot.route_loop = true;
      execute_route_step(0);
    }
  }
  if (strstr(cmd_str, "START_ROUTE:LOOP_NOPID")) {
    if (robot.mode == 3 && route_size > 0) {
      robot.mode3_use_pid = false;
      is_route_running = true;
      robot.route_loop = true;
      execute_route_step(0);
    }
  }

  if ((ptr = strstr(cmd_str, "MOVE:"))) {
    robot.pulses_l = 0;
    robot.pulses_r = 0;
    robot.integral_l = 0;
    robot.integral_r = 0;
    robot.prev_err_l = 0;
    robot.prev_err_r = 0;
    robot.last_time_l = esp_timer_get_time();
    robot.last_time_r = robot.last_time_l;
    is_route_running = false;
    current_route_idx = -1;

    if (sscanf(ptr, "MOVE:FWD,%f", &val1) == 1) {
      robot.target_distance_cm = val1;
      robot.state = STATE_STRAIGHT;
    } else if (sscanf(ptr, "MOVE:BACK,%f", &val1) == 1) {
      robot.target_distance_cm = val1;
      robot.state = STATE_BACK;
    } else if (sscanf(ptr, "MOVE:TURN,%f", &val1) == 1) {
      robot.yaw_target = val1;
      robot.state = STATE_PRE_TURN;
    } else if (strstr(ptr, "MOVE:STOP")) {
      reset_robot_state_internal();
    }
  }

  xSemaphoreGive(xMutex);

  if (need_save) {
    save_config_to_nvs();
  }
}

// ==========================================
// TASK CHÍNH: QUẢN LÝ QUÃNG ĐƯỜNG VÀ XUẤT PWM
// ==========================================
void task_control(void *pv) {
  TickType_t last_wake = xTaskGetTickCount();
  float dt = (float)TIME_STEP_MS / 1000.0;

  while (1) {
    float gz = read_gyro_z();
    int64_t now_us = esp_timer_get_time();

    float raw_gz = gz - gyro_z_offset;
    if (fabs(raw_gz) < 1.0)
      raw_gz = 0;
    robot.absolute_yaw += raw_gz * dt;

    // 🛠️ ĐỌC 4 CẢM BIẾN (Mạch Opto/Cảm biến xuất HIGH khi có vật cản)
#if IGNORE_SENSORS == 1
    int obs_f = 0;
    int obs_b = 0;
    int front_rail_lost = 0;
    int back_rail_lost = 0;
#else
    int obs_f = (gpio_get_level(OBS_FRONT_GPIO) == 1);
    int obs_b = (gpio_get_level(OBS_BACK_GPIO) == 1);
    int front_rail_lost = (gpio_get_level(RAIL_FRONT_GPIO) == 0);
    int back_rail_lost = (gpio_get_level(RAIL_BACK_GPIO) == 0);
#endif

    int off_rail = (front_rail_lost && back_rail_lost);

    xSemaphoreTake(xMutex, portMAX_DELAY);

    // 🛠️ LOGIC TÔNG VẬT CẢN THÔNG MINH
    int limit_hit = 0;
    if (robot.state == STATE_STRAIGHT && obs_f)
      limit_hit = 1;
    if (robot.state == STATE_BACK && obs_b)
      limit_hit = 1;

    if (robot.mode == 0 || robot.is_locked) {
      set_motors(0, 0);
      robot.state = STATE_STOP;
      robot.real_speed_l = 0;
      robot.real_speed_r = 0;
      robot.real_speed_v = 0;
      robot.current_pwm_l = 0;
      robot.current_pwm_r = 0;
      xSemaphoreGive(xMutex);
      vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
      continue;
    }

    // 🛠️ Thêm action_type == 6 (BRAY) vào logic chờ rớt ray
    bool is_waiting_for_rail =
        (robot.mode == 3 && is_route_running && current_route_idx != -1 &&
         (robot_route[current_route_idx].action_type == 3 ||
          robot_route[current_route_idx].action_type == 6));
    bool is_waiting_for_ls =
        (robot.mode == 3 && is_route_running && current_route_idx != -1 &&
         robot_route[current_route_idx].action_type == 5);

    // TH1: Chờ rớt ray (RAY,0 hoặc BRAY,0)
    if (is_waiting_for_rail && off_rail) {
      execute_route_step(current_route_idx + 1);
      xSemaphoreGive(xMutex);
      vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
      continue;
    }

    // TH2: Chờ đụng công tắc hành trình/tiệm cận (LS,0)
    if (is_waiting_for_ls && limit_hit) {
      execute_route_step(current_route_idx + 1);
      xSemaphoreGive(xMutex);
      vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
      continue;
    }

    // TH3: Bảo vệ an toàn (Tai nạn đụng gờ)
    if (limit_hit && !is_waiting_for_ls &&
        (robot.state == STATE_STRAIGHT || robot.state == STATE_BACK)) {
      set_motors(0, 0);
      robot.current_pwm_l = 0;
      robot.current_pwm_r = 0;
      robot.integral_l = 0;
      robot.integral_r = 0;
      robot.prev_err_l = 0;
      robot.prev_err_r = 0;

      if (is_route_running) {
        // CHỈ TẠM DỪNG: Cập nhật lại bộ đếm thời gian để chuẩn bị chạy tiếp
        robot.last_time_l = esp_timer_get_time();
        robot.last_time_r = robot.last_time_l;
      } else {
        // ĐIỀU KHIỂN THỦ CÔNG: Huỷ lệnh hoàn toàn
        reset_robot_state_internal();
      }

      xSemaphoreGive(xMutex);
      vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
      continue;
    }

    if (now_us - robot.last_time_l > 400000) {
      robot.real_speed_l = 0.0;
      dt_us_l = 0;
    } else if (dt_us_l > 0) {
      robot.real_speed_l = DIST_PER_PULSE * 1000000.0f / (float)dt_us_l;
    }

    if (now_us - robot.last_time_r > 400000) {
      robot.real_speed_r = 0.0;
      dt_us_r = 0;
    } else if (dt_us_r > 0) {
      robot.real_speed_r = DIST_PER_PULSE * 1000000.0f / (float)dt_us_r;
    }

    float current_dist_l = robot.pulses_l * DIST_PER_PULSE;
    float current_dist_r = robot.pulses_r * DIST_PER_PULSE;
    float avg_distance_run = (current_dist_l + current_dist_r) / 2.0;
    robot.real_speed_v = (robot.real_speed_l + robot.real_speed_r) / 2.0;

    // LỘ TRÌNH CHẠY AUTO (MODE 3)
    if (robot.mode == 3 && is_route_running && current_route_idx != -1) {
      int current_action = robot_route[current_route_idx].action_type;
      if ((current_action == 1 || current_action == 4) &&
          avg_distance_run >= robot.target_distance_cm) {
        execute_route_step(current_route_idx + 1);
        xSemaphoreGive(xMutex);
        vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
        continue;
      }
    }

    // DỪNG LỆNH MOVE THÔNG THƯỜNG
    if ((robot.mode == 1 || robot.mode == 2) &&
        (robot.state == STATE_STRAIGHT || robot.state == STATE_BACK) &&
        robot.target_distance_cm > 0) {
      if (avg_distance_run >= robot.target_distance_cm) {
        set_motors(0, 0);
        robot.state = STATE_STOP;
        robot.target_distance_cm = 0;
        robot.current_pwm_l = 0;
        robot.current_pwm_r = 0;
        robot.integral_l = 0;
        robot.integral_r = 0;
        robot.prev_err_l = 0;
        robot.prev_err_r = 0;
      }
    }

    switch (robot.state) {
    case STATE_STOP:
      set_motors(0, 0);
      robot.current_pwm_l = 0;
      robot.current_pwm_r = 0;
      break;

    case STATE_STRAIGHT:
    case STATE_BACK: {
      int sign = (robot.state == STATE_STRAIGHT) ? 1 : -1;

      if (robot.mode == 1 || (robot.mode == 3 && !robot.mode3_use_pid)) {
        int scaled_pwm_l = (int)(robot.target_pwm_raw *
                                 (300.0 / 330.0)); // Giảm trái bù cơ khí
        set_motors(sign * scaled_pwm_l, sign * robot.target_pwm_raw);
        robot.current_pwm_r = sign * robot.target_pwm_raw;
        robot.current_pwm_l = sign * scaled_pwm_l;
      } else if (robot.mode == 2 || (robot.mode == 3 && robot.mode3_use_pid)) {
        float err_l = robot.target_speed_cms - robot.real_speed_l;
        robot.integral_l += err_l * dt;
        if (robot.integral_l > 800)
          robot.integral_l = 800;
        if (robot.integral_l < -800)
          robot.integral_l = -800;
        float deriv_l = (err_l - robot.prev_err_l) / dt;
        robot.prev_err_l = err_l;
        int pwm_l = (int)(robot.kp * err_l + robot.ki * robot.integral_l +
                          robot.kd * deriv_l);
        if (pwm_l > 255) pwm_l = 255;
        if (pwm_l < -255) pwm_l = -255;
        if (pwm_l > 0 && pwm_l < 45)
          pwm_l = 45;
        if (pwm_l < 0 && pwm_l > -45)
          pwm_l = -45;

        float err_r = robot.target_speed_cms - robot.real_speed_r;
        robot.integral_r += err_r * dt;
        if (robot.integral_r > 800)
          robot.integral_r = 800;
        if (robot.integral_r < -800)
          robot.integral_r = -800;
        float deriv_r = (err_r - robot.prev_err_r) / dt;
        robot.prev_err_r = err_r;
        int pwm_r = (int)(robot.kp * err_r + robot.ki * robot.integral_r +
                          robot.kd * deriv_r);
        if (pwm_r > 255) pwm_r = 255;
        if (pwm_r < -255) pwm_r = -255;
        if (pwm_r > 0 && pwm_r < 45)
          pwm_r = 45;
        if (pwm_r < 0 && pwm_r > -45)
          pwm_r = -45;

        set_motors(sign * pwm_l, sign * pwm_r);
        robot.current_pwm_l = sign * pwm_l;
        robot.current_pwm_r = sign * pwm_r;
      }
      break;
    }

    case STATE_PRE_TURN:
      set_motors(0, 0);
      robot.yaw_current = 0;
      robot.state = STATE_TURN;
      break;

    case STATE_TURN: {
      float raw_gz = gz - gyro_z_offset;
      if (fabs(raw_gz) < 1.0)
        raw_gz = 0;
      robot.yaw_current += raw_gz * dt;
    }

      if (robot.yaw_target > 0) {
        if (robot.yaw_current < robot.yaw_target - 2.0) {
          set_motors(130, -130);
          robot.current_pwm_l = 130;
          robot.current_pwm_r = -130;
        } else {
          if (robot.mode == 3 && is_route_running)
            execute_route_step(current_route_idx + 1);
          else {
            set_motors(0, 0);
            robot.state = STATE_STOP;
          }
        }
      } else {
        if (robot.yaw_current > robot.yaw_target + 2.0) {
          set_motors(-130, 130);
          robot.current_pwm_l = -130;
          robot.current_pwm_r = 130;
        } else {
          if (robot.mode == 3 && is_route_running)
            execute_route_step(current_route_idx + 1);
          else {
            set_motors(0, 0);
            robot.state = STATE_STOP;
          }
        }
      }
      break;
    }
    xSemaphoreGive(xMutex);
    vTaskDelayUntil(&last_wake, pdMS_TO_TICKS(TIME_STEP_MS));
  }
}

// ==========================================
// TASK NÚT BẤM (2 NÚT RIÊNG BIỆT)
// ==========================================
void task_button(void *pv) {
  while (1) {
    // Nhấn nút Mở khóa (Xanh)
    if (gpio_get_level(BTN_UNLOCK_GPIO) == 0 && robot.is_locked) {
      xSemaphoreTake(xMutex, portMAX_DELAY);
      robot.is_locked = false;
      update_status_lights();
      ESP_LOGI(TAG, "HỆ THỐNG: Đã MỞ KHÓA. Đèn XANH sáng!");
      xSemaphoreGive(xMutex);
      while (gpio_get_level(BTN_UNLOCK_GPIO) == 0)
        vTaskDelay(pdMS_TO_TICKS(10));
    }

    // Nhấn nút Khóa (Đỏ)
    if (gpio_get_level(BTN_LOCK_GPIO) == 0 && !robot.is_locked) {
      xSemaphoreTake(xMutex, portMAX_DELAY);
      robot.is_locked = true;
      reset_robot_state_internal();
      update_status_lights();
      ESP_LOGE(TAG, "HỆ THỐNG: Đã KHÓA AN TOÀN. Đèn ĐỎ sáng!");
      xSemaphoreGive(xMutex);
      while (gpio_get_level(BTN_LOCK_GPIO) == 0)
        vTaskDelay(pdMS_TO_TICKS(10));
    }

    vTaskDelay(pdMS_TO_TICKS(50));
  }
}

// ==========================================
// TASK UART (GỬI THÔNG TIN LÊN WEB)
// ==========================================
void task_uart(void *pv) {
  uint8_t rx_buf[128];
  char tx_buf[256], status_str[16], lock_str[16];
  static char line_buf[256];
  static int line_pos = 0;

  while (1) {
    int len = uart_read_bytes(UART_NUM_1, rx_buf, 127, pdMS_TO_TICKS(20));
    if (len > 0) {
      for (int i = 0; i < len; i++) {
        if (rx_buf[i] == '\n' || rx_buf[i] == '\r') {
          if (line_pos > 0) {
            line_buf[line_pos] = '\0';
            process_command(line_buf);
            line_pos = 0;
          }
        } else {
          if (line_pos < 255)
            line_buf[line_pos++] = rx_buf[i];
        }
      }
    }

    // Đọc lại trạng thái cảm biến để bắn lên Web
#if IGNORE_SENSORS == 1
    int obs_f = 0;
    int obs_b = 0;
    int limit_hit = 0;
    int front_rail = 1;
    int back_rail = 1;
#else
    int obs_f = (gpio_get_level(OBS_FRONT_GPIO) == 1);
    int obs_b = (gpio_get_level(OBS_BACK_GPIO) == 1);
    int limit_hit = (obs_f || obs_b); // Gộp cảnh báo 2 đầu gửi lên Web

    int front_rail = (gpio_get_level(RAIL_FRONT_GPIO) == 1);
    int back_rail = (gpio_get_level(RAIL_BACK_GPIO) == 1);
#endif

    float bat_v = read_battery_voltage();
    int bat_pct = 0;
    if (bat_v >= 12.6)
      bat_pct = 100;
    else if (bat_v <= 10.5)
      bat_pct = 0;
    else
      bat_pct = (int)((bat_v - 10.5) / (12.6 - 10.5) * 100.0);

    xSemaphoreTake(xMutex, portMAX_DELAY);
    switch (robot.state) {
    case STATE_STRAIGHT:
      strcpy(status_str, "straight");
      break;
    case STATE_BACK:
      strcpy(status_str, "back");
      break;
    case STATE_PRE_TURN:
    case STATE_TURN:
      strcpy(status_str, "turn");
      break;
    default:
      strcpy(status_str, "stop");
      break;
    }
    strcpy(lock_str, robot.is_locked ? "locked" : "unlocked");

    snprintf(tx_buf, sizeof(tx_buf),
             "DATA|STATUS:%s|LOCK:%s|MODE:%d|PID:%.2f,%.2f,%.2f|V_L:%.1f|P_L:%"
             "d|V_R:%.1f|P_R:%d|V_XM:%.1f|YAW:%.1f|TG_P:%d|LS:%d|F_RAIL:%d|B_"
             "RAIL:%d|BAT_V:%.1f|BAT_P:%d\n",
             status_str, lock_str, robot.mode, robot.kp, robot.ki, robot.kd,
             robot.real_speed_l, robot.current_pwm_l, robot.real_speed_r,
             robot.current_pwm_r, robot.real_speed_v, robot.absolute_yaw,
             robot.target_pwm_raw, limit_hit, front_rail, back_rail, bat_v,
             bat_pct);
    xSemaphoreGive(xMutex);

    uart_write_bytes(UART_NUM_1, tx_buf, strlen(tx_buf));
    vTaskDelay(pdMS_TO_TICKS(200));
  }
}

// ==========================================
// MAIN
// ==========================================
void app_main() {
  esp_err_t ret = nvs_flash_init();
  if (ret == ESP_ERR_NVS_NO_FREE_PAGES ||
      ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
    nvs_flash_erase();
    nvs_flash_init();
  }

  init_hardware();
  load_config_from_nvs();

  vTaskDelay(pdMS_TO_TICKS(100));

  // Đã trả lại quyền cho La Bàn MPU6050
  float sum = 0;
  for (int i = 0; i < 100; i++) {
    sum += read_gyro_z();
    vTaskDelay(pdMS_TO_TICKS(10));
  }
  gyro_z_offset = sum / 100.0;

  xMutex = xSemaphoreCreateMutex();

  xTaskCreatePinnedToCore(task_control, "CTRL_TASK", 4096, NULL, 10, NULL, 1);
  xTaskCreatePinnedToCore(task_uart, "UART_TASK", 4096, NULL, 5, NULL, 0);
  xTaskCreatePinnedToCore(task_button, "BTN_TASK", 2048, NULL, 5, NULL, 0);
}