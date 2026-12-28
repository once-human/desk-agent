#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/ps/IOPowerSources.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>

#include "_cgo_export.h"
#include "mac.h"

// ---- focus, power and music notifications ----

// Only the bundle id and pid are read. Window titles would need a permission
// this program never asks for.
static void report_front(NSRunningApplication *app) {
  goFocus((char *)(app.bundleIdentifier ?: @"").UTF8String, app.processIdentifier);
}

static void observe_player(NSString *notification, const char *player) {
  [NSDistributedNotificationCenter.defaultCenter
      addObserverForName:notification
                  object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification *n) {
                NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
                  id v = n.userInfo[key];
                  return [v isKindOfClass:NSString.class] ? v : @"";
                };
                goPlayer((char *)player, (char *)text(@"Player State").UTF8String,
                         (char *)text(@"Name").UTF8String, (char *)text(@"Artist").UTF8String);
              }];
}

void mac_run(void) {
  @autoreleasepool {
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    NSNotificationCenter *nc = ws.notificationCenter;
    NSOperationQueue *q = NSOperationQueue.mainQueue;
    [nc addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:q
                usingBlock:^(NSNotification *n) { report_front(n.userInfo[NSWorkspaceApplicationKey]); }];
    [nc addObserverForName:NSWorkspaceDidTerminateApplicationNotification object:nil queue:q
                usingBlock:^(NSNotification *n) {
                  NSRunningApplication *a = n.userInfo[NSWorkspaceApplicationKey];
                  goQuit((char *)(a.bundleIdentifier ?: @"").UTF8String);
                }];
    // macOS waits for these blocks before it sleeps or logs out, which is what
    // lets the final sample leave.
    [nc addObserverForName:NSWorkspaceWillSleepNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) { goPower(0); }];
    [nc addObserverForName:NSWorkspaceDidWakeNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) { goPower(1); }];
    [nc addObserverForName:NSWorkspaceWillPowerOffNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) { goPower(2); }];
    observe_player(@"com.apple.Music.playerInfo", "music");
    observe_player(@"com.spotify.client.PlaybackStateChanged", "spotify");
    if (ws.frontmostApplication) report_front(ws.frontmostApplication);
  }
  CFRunLoopRun();
}

void mac_stop(void) { CFRunLoopStop(CFRunLoopGetMain()); }

int mac_front(char *bundle, int len) {
  @autoreleasepool {
    NSRunningApplication *a = NSWorkspace.sharedWorkspace.frontmostApplication;
    strlcpy(bundle, a.bundleIdentifier.UTF8String ?: "", len);
    return a ? a.processIdentifier : 0;
  }
}

// ---- idle, lid, battery ----

double mac_idle_seconds(void) {
  return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType);
}

// Lid closed counts as away only when no other screen is connected: with one,
// a closed lid is just desk mode.
bool mac_lid_away(void) {
  io_registry_entry_t root = IORegistryEntryFromPath(kIOMainPortDefault, "IOService:/IOResources/IOPMrootDomain");
  if (!root) root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
  if (!root) return false;
  CFTypeRef v = IORegistryEntryCreateCFProperty(root, CFSTR("AppleClamshellState"), NULL, 0);
  IOObjectRelease(root);
  bool closed = v && CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue(v);
  if (v) CFRelease(v);
  if (!closed) return false;
  CGDirectDisplayID ids[16];
  uint32_t n = 0;
  if (CGGetActiveDisplayList(16, ids, &n) != kCGErrorSuccess) return true;
  for (uint32_t i = 0; i < n; i++)
    if (!CGDisplayIsBuiltin(ids[i])) return false;
  return true;
}

int mac_battery(int *pct, bool *charging) {
  int found = 0;
  CFTypeRef info = IOPSCopyPowerSourcesInfo();
  if (!info) return 0;
  CFArrayRef list = IOPSCopyPowerSourcesList(info);
  for (CFIndex i = 0; list && i < CFArrayGetCount(list) && !found; i++) {
    NSDictionary *d = (__bridge NSDictionary *)IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(list, i));
    if (![d[@kIOPSTypeKey] isEqual:@kIOPSInternalBatteryType]) continue;
    int cur = [d[@kIOPSCurrentCapacityKey] intValue], max = [d[@kIOPSMaxCapacityKey] intValue];
    if (max <= 0) continue;
    *pct = (int)(100.0 * cur / max + 0.5);
    *charging = [d[@kIOPSIsChargingKey] boolValue] || [d[@kIOPSIsChargedKey] boolValue];
    found = 1;
  }
  if (list) CFRelease(list);
  CFRelease(info);
  return found;
}

// ---- microphone ----

// Asks Core Audio which processes are recording. No audio is touched, so no
// microphone permission is needed. macOS's own listeners (Siri, dictation) are
// skipped: they aren't calls.
bool mac_mic_in_use(void) {
  if (@available(macOS 14.4, *)) {
    AudioObjectPropertyAddress a = {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &size) != noErr || size == 0) return false;
    AudioObjectID *ids = malloc(size);
    bool used = false;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, ids) == noErr) {
      for (UInt32 i = 0; i < size / sizeof(AudioObjectID) && !used; i++) {
        UInt32 running = 0, s = sizeof running;
        a.mSelector = kAudioProcessPropertyIsRunningInput;
        if (AudioObjectGetPropertyData(ids[i], &a, 0, NULL, &s, &running) != noErr || !running) continue;
        CFStringRef b = NULL;
        s = sizeof b;
        a.mSelector = kAudioProcessPropertyBundleID;
        AudioObjectGetPropertyData(ids[i], &a, 0, NULL, &s, &b);
        NSString *bundle = b ? CFBridgingRelease(b) : @"";
        bool apple = [bundle hasPrefix:@"com.apple."] && ![bundle isEqual:@"com.apple.FaceTime"] &&
                     ![bundle isEqual:@"com.apple.avconferenced"] && ![bundle hasPrefix:@"com.apple.WebKit"] &&
                     ![bundle hasPrefix:@"com.apple.Safari"];
        if (!apple && bundle.length) used = true;
      }
    }
    free(ids);
    return used;
  }
  return false;
}

// ---- load ----

bool mac_read_load(mac_load *o) {
  mach_port_t host = mach_host_self();
  host_cpu_load_info_data_t cpu;
  mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
  bool ok = host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &n) == KERN_SUCCESS;
  vm_statistics64_data_t vm;
  n = HOST_VM_INFO64_COUNT;
  ok = ok && host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &n) == KERN_SUCCESS;
  mach_port_deallocate(mach_task_self(), host);
  if (!ok) return false;
  o->cpu_total = 0;
  for (int i = 0; i < CPU_STATE_MAX; i++) o->cpu_total += cpu.cpu_ticks[i];
  o->cpu_idle = cpu.cpu_ticks[CPU_STATE_IDLE];
  // The same sum Activity Monitor calls "Memory Used": app + wired + compressed.
  uint64_t app = vm.internal_page_count > vm.purgeable_count ? vm.internal_page_count - vm.purgeable_count : 0;
  o->mem_used = (app + vm.wire_count + vm.compressor_page_count) * (uint64_t)vm_kernel_page_size;
  size_t s = sizeof o->mem_total;
  sysctlbyname("hw.memsize", &o->mem_total, &s, NULL, 0);
  struct xsw_usage sw = {0};
  s = sizeof sw;
  sysctlbyname("vm.swapusage", &sw, &s, NULL, 0);
  o->swap_used = sw.xsu_used;
  o->swap_total = sw.xsu_total;
  return true;
}

uint64_t mac_footprint(int pid) {
  struct rusage_info_v2 r;
  return proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r) == 0 ? r.ri_phys_footprint : 0;
}

uint64_t mac_cpu_ns(int pid) {
  struct rusage_info_v2 r;
  if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r) != 0) return 0;
  static mach_timebase_info_data_t tb;
  if (!tb.denom) mach_timebase_info(&tb);
  return (r.ri_user_time + r.ri_system_time) * tb.numer / tb.denom;
}

// ---- processes and apps ----

bool mac_cwd(int pid, char *buf, int len) {
  struct proc_vnodepathinfo v;
  if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, sizeof v) != sizeof v) return false;
  strlcpy(buf, v.pvi_cdir.vip_path, len);
  return buf[0] != 0;
}

bool mac_app_info(const char *bundle, char *name, int nlen, char *category, int clen) {
  @autoreleasepool {
    NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@(bundle)];
    if (!u) return false;
    NSString *n = [NSFileManager.defaultManager displayNameAtPath:u.path];
    if ([n hasSuffix:@".app"]) n = n.stringByDeletingPathExtension;
    id c = [NSBundle bundleWithURL:u].infoDictionary[@"LSApplicationCategoryType"];
    strlcpy(name, n.UTF8String ?: "", nlen);
    strlcpy(category, [c isKindOfClass:NSString.class] ? [c UTF8String] : "", clen);
    return name[0] != 0;
  }
}
