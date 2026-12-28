package main

import (
	"context"
	"log/slog"
	"runtime"
	"strings"
	"time"

	"github.com/once-human/desk-agent/internal/catalog"
	"github.com/once-human/desk-agent/internal/gitrepo"
	"github.com/once-human/desk-agent/internal/hypr"
	"github.com/once-human/desk-agent/internal/idle"
	"github.com/once-human/desk-agent/internal/logind"
	"github.com/once-human/desk-agent/internal/mac"
	"github.com/once-human/desk-agent/internal/sample"
	"github.com/once-human/desk-agent/internal/scan"
)

// macOS: see internal/mac. Nothing here needs a permission.

// macOS delivers its notifications on the main thread only.
func init() { runtime.LockOSThread() }

func setupPlatform() {
	gitrepo.Skip = mac.Protected
	catalog.InstalledName = func(id string) string { n, _, _ := mac.AppInfo(id); return n }
}

func runMain(fn func()) { mac.Main(fn) }

func readBattery() *sample.Battery {
	pct, charging, ok := mac.Battery()
	if !ok {
		return nil
	}
	return &sample.Battery{Pct: pct, Charging: charging}
}

func micInUse() bool                   { return mac.MicInUse() }
func newSysReader() func() *sample.Sys { return new(mac.Sys).Read }

func watchFocus(ctx context.Context, _ *slog.Logger, onFocus func(hypr.Focus)) {
	// The handler runs on the main thread, so the work is passed on: only the
	// newest focus matters if several arrive at once.
	next := make(chan hypr.Focus, 1)
	mac.Set(mac.Handlers{Focus: func(bundle string, pid int) {
		select {
		case <-next:
		default:
		}
		next <- hypr.Focus{Class: bundle, PID: pid}
	}})
	for {
		select {
		case <-ctx.Done():
			return
		case f := <-next:
			onFocus(f)
		}
	}
}

func watchIdle(ctx context.Context, _ *slog.Logger, th []time.Duration, onReady func(), onEvent func(idle.Event)) error {
	onReady()
	mac.WatchIdle(ctx, th, onEvent)
	return nil
}

func watchPower(ctx context.Context, _ *slog.Logger, ev logind.Events) error {
	mac.Set(mac.Handlers{Sleep: ev.OnSleep, Wake: ev.OnResume, PowerOff: ev.OnShutdown})
	mac.WatchLid(ctx, ev.OnLid)
	return nil
}

func newMedia(_ *catalog.Apps, _ *slog.Logger, onMedia func(*sample.Media)) mediaWatcher {
	return mac.NewMedia(onMedia)
}

// installedApps asks macOS about each app that was focused: its name and its
// App Store category, in the freedesktop words scan already understands.
func installedApps(_ string, seen map[string]int) []scan.Desktop {
	words := map[string]string{
		"developer-tools": "Development", "social-networking": "InstantMessaging", "graphics-design": "Graphics",
		"photography": "Photography", "video": "Video", "music": "Audio", "entertainment": "Video",
	}
	var out []scan.Desktop
	for id := range seen {
		if name, cat, ok := mac.AppInfo(id); ok {
			d := scan.Desktop{Name: name, WMClass: id}
			if w := words[strings.TrimPrefix(cat, "public.app-category.")]; w != "" {
				d.Categories = []string{w}
			}
			out = append(out, d)
		}
	}
	return out
}

func repoFor(f hypr.Focus, editor bool) string { return mac.RepoFor(f.Class, f.PID, editor) }
