#ifndef APP_MONITOR_H
#define APP_MONITOR_H

void monitor_start(int sensor_ready);
void monitor_stop(void);
int monitor_owns_heartbeat(void);
int monitor_poll(void);

#endif
