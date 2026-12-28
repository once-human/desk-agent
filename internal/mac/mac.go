//go:build darwin

// Package mac reads the signals desk-agent needs from macOS: the focused app,
// idle time, sleep and lid, battery, microphone use, music and system load.
//
// Privacy: it asks for no permission at all. Window titles, keystrokes and
// screen contents need one, so this program could not read them if it tried.
package mac

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework AppKit -framework CoreAudio -framework IOKit -framework CoreGraphics
#include <stdlib.h>
#include "mac.h"
*/
import "C"

import (
	"os"
	"strings"
	"sync"
	"unsafe"
)

// Player is a state change announced by Music or Spotify.
type Player struct{ ID, Status, Title, Artist string }

type focus struct {
	bundle string
	pid    int
}

// Handlers are called on the main thread, one at a time. Sleep and PowerOff
// may block for a few seconds: macOS waits for them.
type Handlers struct {
	Focus                 func(bundle string, pid int)
	Player                func(Player)
	Sleep, Wake, PowerOff func()
}

var (
	mu        sync.Mutex
	h         Handlers
	lastFocus *focus // replayed to a handler that is set late
)

// Set merges the non-nil handlers in n into the active ones.
func Set(n Handlers) {
	mu.Lock()
	defer mu.Unlock()
	if n.Focus != nil {
		h.Focus = n.Focus
		if f := lastFocus; f != nil {
			go n.Focus(f.bundle, f.pid)
		}
	}
	if n.Player != nil {
		h.Player = n.Player
	}
	if n.Sleep != nil {
		h.Sleep = n.Sleep
	}
	if n.Wake != nil {
		h.Wake = n.Wake
	}
	if n.PowerOff != nil {
		h.PowerOff = n.PowerOff
	}
}

func handlers() Handlers { mu.Lock(); defer mu.Unlock(); return h }

// Main delivers macOS notifications while fn runs, and returns when fn does.
// It must be called from the main thread.
func Main(fn func()) {
	go func() { fn(); C.mac_stop() }()
	C.mac_run()
}

//export goFocus
func goFocus(bundle *C.char, pid C.int) {
	b := strings.ToLower(C.GoString(bundle))
	if b == "com.apple.loginwindow" || b == "com.apple.screensaver.engine" {
		b, pid = "", 0 // locked: nothing is in front of you
	}
	mu.Lock()
	lastFocus = &focus{b, int(pid)}
	f := h.Focus
	mu.Unlock()
	if f != nil {
		f(b, int(pid))
	}
}

//export goPlayer
func goPlayer(id, status, title, artist *C.char) {
	if f := handlers().Player; f != nil {
		f(Player{C.GoString(id), C.GoString(status), C.GoString(title), C.GoString(artist)})
	}
}

//export goQuit
func goQuit(bundle *C.char) {
	f := handlers().Player
	if f == nil {
		return
	}
	switch strings.ToLower(C.GoString(bundle)) {
	case "com.apple.music":
		f(Player{ID: "music", Status: "Stopped"})
	case "com.spotify.client":
		f(Player{ID: "spotify", Status: "Stopped"})
	}
}

//export goPower
func goPower(what C.int) {
	hs := handlers()
	if f := []func(){hs.Sleep, hs.Wake, hs.PowerOff}[what]; f != nil {
		f()
	}
}

// Front asks which app is in front right now (used by doctor).
func Front() (bundle string, pid int) {
	var buf [256]C.char
	pid = int(C.mac_front(&buf[0], C.int(len(buf))))
	return strings.ToLower(C.GoString(&buf[0])), pid
}

// IdleSeconds is the time since the last key press, click or pointer move.
func IdleSeconds() float64 { return float64(C.mac_idle_seconds()) }

// LidAway reports a closed lid with no other screen connected.
func LidAway() bool { return bool(C.mac_lid_away()) }

// Battery returns the charge, or ok=false on a desktop Mac.
func Battery() (pct int, charging, ok bool) {
	var p C.int
	var c C.bool
	ok = C.mac_battery(&p, &c) == 1
	return int(p), bool(c), ok
}

// MicInUse reports whether an app is recording from a microphone.
func MicInUse() bool { return bool(C.mac_mic_in_use()) }

// Load is whole-machine CPU ticks and memory in bytes.
type Load struct{ CPUTotal, CPUIdle, MemUsed, MemTotal, SwapUsed, SwapTotal uint64 }

func ReadLoad() (Load, bool) {
	var l C.mac_load
	if !C.mac_read_load(&l) {
		return Load{}, false
	}
	return Load{uint64(l.cpu_total), uint64(l.cpu_idle), uint64(l.mem_used), uint64(l.mem_total), uint64(l.swap_used), uint64(l.swap_total)}, true
}

// Footprint is a process's memory as Activity Monitor shows it, in bytes.
func Footprint(pid int) uint64 { return uint64(C.mac_footprint(C.int(pid))) }

// SelfCPU is the CPU time this process has used, in nanoseconds.
func SelfCPU() uint64 { return uint64(C.mac_cpu_ns(C.int(os.Getpid()))) }

// Cwd is a process's working directory, or "" if it belongs to someone else.
func Cwd(pid int) string {
	var buf [1024]C.char
	if !C.mac_cwd(C.int(pid), &buf[0], C.int(len(buf))) {
		return ""
	}
	return C.GoString(&buf[0])
}

// AppInfo looks an installed app up by bundle id: its name in Finder and its
// App Store category.
func AppInfo(bundle string) (name, category string, ok bool) {
	b := C.CString(bundle)
	defer C.free(unsafe.Pointer(b))
	var n, c [256]C.char
	if !C.mac_app_info(b, &n[0], C.int(len(n)), &c[0], C.int(len(c))) {
		return "", "", false
	}
	return C.GoString(&n[0]), C.GoString(&c[0]), true
}
