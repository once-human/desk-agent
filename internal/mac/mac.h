#pragma once
#include <stdbool.h>
#include <stdint.h>

void mac_run(void);
void mac_stop(void);

int mac_front(char *bundle, int len);
double mac_idle_seconds(void);
bool mac_lid_away(void);
int mac_battery(int *pct, bool *charging);
bool mac_mic_in_use(void);

typedef struct {
  uint64_t cpu_total, cpu_idle;
  uint64_t mem_used, mem_total, swap_used, swap_total;
} mac_load;
bool mac_read_load(mac_load *out);

uint64_t mac_footprint(int pid);
uint64_t mac_cpu_ns(int pid);
bool mac_cwd(int pid, char *buf, int len);
bool mac_app_info(const char *bundle, char *name, int nlen, char *category, int clen);
