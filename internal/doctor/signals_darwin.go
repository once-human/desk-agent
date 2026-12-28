package doctor

import (
	"context"
	"fmt"

	"github.com/once-human/desk-agent/internal/config"
	"github.com/once-human/desk-agent/internal/mac"
)

const startHint = "open the Desk Agent app, or run ./install.sh"

var platformChecks = []Check{
	{"focused app", checkFocus},
	{"idle", checkIdle},
	{"lid and sleep", checkLid},
	{"music", checkMusic},
	{"microphone", checkMic},
	{"memory and cpu", checkLoad},
	{"battery", checkBattery},
}

// checkFocus reports the focused app's bundle id only; titles are never read.
func checkFocus(_ context.Context, _ config.Config) Result {
	bundle, pid := mac.Front()
	if bundle == "" {
		return Result{OK, "nothing in front right now"}
	}
	d := fmt.Sprintf("focused app id %q", bundle)
	if r := mac.RepoFor(bundle, pid, true); r != "" {
		d += ", working in repo " + r
	}
	return Result{OK, d}
}

func checkIdle(_ context.Context, _ config.Config) Result {
	return Result{OK, fmt.Sprintf("last input %.0f s ago", mac.IdleSeconds())}
}

func checkLid(_ context.Context, _ config.Config) Result {
	if mac.LidAway() {
		return Result{OK, "lid closed, no other screen: you count as away"}
	}
	return Result{OK, "lid open, or closed with another screen connected"}
}

func checkMusic(_ context.Context, _ config.Config) Result {
	return Result{OK, "Music and Spotify announce their own changes; YouTube needs the browser extension"}
}

func checkMic(_ context.Context, _ config.Config) Result {
	if mac.MicInUse() {
		return Result{OK, "an app is recording (counts as a call)"}
	}
	return Result{OK, "not in use"}
}

func checkLoad(_ context.Context, _ config.Config) Result {
	s := new(mac.Sys).Read()
	if s == nil {
		return Result{Warn, "unavailable"}
	}
	return Result{OK, fmt.Sprintf("%.1f of %.1f GB memory in use, up %.1f h", s.MemGB, s.TotalGB, s.UptimeH)}
}

func checkBattery(_ context.Context, cfg config.Config) Result {
	if !cfg.Battery {
		return Result{Skip, "disabled in config"}
	}
	pct, charging, ok := mac.Battery()
	if !ok {
		return Result{Skip, "no battery found"}
	}
	return Result{OK, fmt.Sprintf("%d%%, charging=%v", pct, charging)}
}
