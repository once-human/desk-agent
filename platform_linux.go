package main

import (
	"context"
	"log/slog"
	"time"

	"github.com/once-human/desk-agent/internal/battery"
	"github.com/once-human/desk-agent/internal/catalog"
	"github.com/once-human/desk-agent/internal/hypr"
	"github.com/once-human/desk-agent/internal/idle"
	"github.com/once-human/desk-agent/internal/logind"
	"github.com/once-human/desk-agent/internal/mic"
	"github.com/once-human/desk-agent/internal/mpris"
	"github.com/once-human/desk-agent/internal/proctree"
	"github.com/once-human/desk-agent/internal/sample"
	"github.com/once-human/desk-agent/internal/scan"
	"github.com/once-human/desk-agent/internal/sysstat"
)

// Linux: Hyprland, the Wayland idle protocol, logind, MPRIS and /proc.

func setupPlatform() {}

func runMain(fn func()) { fn() }

func readBattery() *sample.Battery { return battery.Read() }
func micInUse() bool               { return mic.InUse() }
func newSysReader() func() *sample.Sys {
	return sysstat.New().Read
}

func watchFocus(ctx context.Context, log *slog.Logger, onFocus func(hypr.Focus)) {
	hypr.Watch(ctx, log, onFocus)
}

func watchIdle(ctx context.Context, log *slog.Logger, th []time.Duration, onReady func(), onEvent func(idle.Event)) error {
	return idle.Watch(ctx, log, th, onReady, onEvent)
}

func watchPower(ctx context.Context, log *slog.Logger, ev logind.Events) error {
	return logind.Run(ctx, log, ev)
}

func newMedia(apps *catalog.Apps, log *slog.Logger, onMedia func(*sample.Media)) mediaWatcher {
	return mpris.NewWatcher(apps, log, onMedia)
}

// installedApps lists what scan-apps can name the focused classes from.
func installedApps(home string, _ map[string]int) []scan.Desktop {
	return scan.LoadDesktops(scan.DesktopDirs(home))
}

func repoFor(f hypr.Focus, editor bool) string { return proctree.Proc{}.RepoFor(f.PID, editor) }
