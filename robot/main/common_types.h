#ifndef COMMON_TYPES_H
#define COMMON_TYPES_H

#define MAX_ACTIONS 15 // Tối đa 15 hành động trong 1 chuỗi

typedef enum {
    MOVE_FORWARD = 0,
    MOVE_BACKWARD,
    TURN_LEFT,
    TURN_RIGHT,
    STOP_MOTOR
} direction_t;

typedef struct {
    direction_t dir;
    uint32_t duration_ms;
} robot_action_t;

typedef struct {
    int speed; // Xung PWM (0-255)
    int num_actions;
    robot_action_t actions[MAX_ACTIONS];
} command_packet_t;

#endif