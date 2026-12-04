/*------------------------------------------------------------
 * 자동 감시: 64샘플 수집 → PL 판정 → 유효 프레임마다 heartbeat
 * 감시 중 수집/추론 오류는 소프트웨어에 래치하고 heartbeat를 멈춘다.
 * 구동 중에는 기존 PL watchdog이 PWM을 차단한다.
 *------------------------------------------------------------*/
#include <stdint.h>
#include <stdio.h>
#include "app_monitor.h"
#include "app_inference.h"
#include "app_platform.h"
#include "app_registers.h"
#include "app_telemetry.h"
#include "sensor_spi.h"
#include "xil_io.h"

/* 64샘플 최대 간격과 PL timeout에 여유를 둔다. PL watchdog은 500 ms다. */
#define FRAME_TIMEOUT_US 400000U

typedef enum {
    MONITOR_OFF,
    MONITOR_RUNNING,
    MONITOR_FAULT
} monitor_state;

static monitor_state state;
static int16_t samples[64];
static unsigned sample_index;
static uint64_t previous_sample_time;
static uint64_t last_valid_time;
static uint32_t completed_frames;

void monitor_start(int sensor_ready)
{
    if (state == MONITOR_FAULT) {
        puts("MONITOR,REJECT,clear fault with A");
        return;
    }
    if (state == MONITOR_RUNNING) {
        return;
    }
    if (!sensor_ready) {
        puts("MONITOR,REJECT,run i first");
        return;
    }

    sample_index = 0;
    completed_frames = 0;
    state = MONITOR_RUNNING;
    last_valid_time = platform_ticks();
    platform_heartbeat();
    puts("MONITOR,START");
}

void monitor_stop(void)
{
    if (state == MONITOR_FAULT && Xil_In32(CONTROL_BASE_ADDRESS + REG_MOTOR_ARMED) != 0) {
        puts("MONITOR,REJECT,disarm with SW0 first");
        return;
    }
    state = MONITOR_OFF;
    puts("MONITOR,STOP");
}

int monitor_owns_heartbeat(void)
{
    return state != MONITOR_OFF;
}

static void monitor_fault(const char *reason)
{
    state = MONITOR_FAULT;
    printf("MONITOR,FAULT,%s\r\n", reason);
}

static int frame_deadline_expired(uint64_t now)
{
    return platform_microseconds(now - last_valid_time) >= FRAME_TIMEOUT_US;
}

static void finish_frame(void)
{
    uint32_t class_id;
    uint64_t now;
    int result;

    if (frame_deadline_expired(platform_ticks())) {
        monitor_fault("FRAME_TIMEOUT");
        return;
    }
    result = inference_run_live(samples, &class_id);
    if (result) {
        monitor_fault(result == INFERENCE_TIMEOUT ? "PL_TIMEOUT" : "PL_STATUS");
        return;
    }
    now = platform_ticks();
    if (frame_deadline_expired(now)) {
        monitor_fault("FRAME_TIMEOUT");
        return;
    }

    last_valid_time = now;
    platform_heartbeat();
    completed_frames++;
    sample_index = 0;
    /* 주기 바이너리 telemetry를 송신할 때는 매 프레임 텍스트를 생략한다. */
    if (!telemetry_is_streaming()) {
        printf("MONITOR,FRAME,%lu,%lu\r\n", (unsigned long)completed_frames,
               (unsigned long)class_id);
    }
}

/* UART와 telemetry를 처리할 수 있도록 한 번에 센서 샘플 하나만 읽는다. */
int monitor_poll(void)
{
    uint32_t interval_us;
    int result;

    if (state != MONITOR_RUNNING) {
        return 0;
    }
    if (frame_deadline_expired(platform_ticks())) {
        monitor_fault("FRAME_TIMEOUT");
        return 1;
    }
    if (sample_index == 0 && sensor_begin_window()) {
        monitor_fault("SENSOR_IO");
        return 1;
    }

    result = sensor_read_window_sample(sample_index, &previous_sample_time,
                                       &samples[sample_index], &interval_us);
    if (result) {
        monitor_fault(result == SENSOR_CAPTURE_TIMING_ERROR ? "SAMPLE_TIMING" : "SENSOR_IO");
        return 1;
    }
    sample_index++;
    if (sample_index == sizeof samples / sizeof samples[0]) {
        finish_frame();
    }
    return 1;
}
