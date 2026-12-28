// Package paths resolves the XDG locations desk-agent uses.
package paths

import (
	"os"
	"path/filepath"
	"runtime"
)

const app = "desk-agent"

func home() string {
	if h, err := os.UserHomeDir(); err == nil {
		return h
	}
	return "."
}

func xdg(env, fallback string) string {
	if v := os.Getenv(env); v != "" && filepath.IsAbs(v) {
		return v
	}
	return filepath.Join(home(), fallback)
}

// ConfigDir is ~/.config/desk-agent.
func ConfigDir() string { return filepath.Join(xdg("XDG_CONFIG_HOME", ".config"), app) }

// StateDir is ~/.local/state/desk-agent (queue, pause flag).
func StateDir() string { return filepath.Join(xdg("XDG_STATE_HOME", ".local/state"), app) }

// DataDir is ~/.local/share/desk-agent.
func DataDir() string { return filepath.Join(xdg("XDG_DATA_HOME", ".local/share"), app) }

// RuntimeDir is $XDG_RUNTIME_DIR/desk-agent. It is per-user and mode 0700 on
// systemd systems, which is why the control and extension sockets live here.
// macOS has no such directory, and $TMPDIR differs between the agent and the
// programs that call it (Claude Code sets its own), so it goes in StateDir.
func RuntimeDir() string {
	if v := os.Getenv("XDG_RUNTIME_DIR"); v != "" {
		return filepath.Join(v, app)
	}
	if runtime.GOOS == "darwin" {
		return filepath.Join(StateDir(), "run")
	}
	return filepath.Join(os.TempDir(), app+"-"+itoa(os.Getuid()))
}

func ConfigFile() string { return filepath.Join(ConfigDir(), "config.toml") }
func KeyFile() string    { return filepath.Join(ConfigDir(), "key") }
func SitesFile() string  { return filepath.Join(ConfigDir(), "sites.toml") }
func AppsFile() string   { return filepath.Join(ConfigDir(), "apps.toml") }
func QueueFile() string  { return filepath.Join(StateDir(), "queue.jsonl") }
func PausedFile() string { return filepath.Join(StateDir(), "paused") }

func CtlSocket() string     { return filepath.Join(RuntimeDir(), "ctl.sock") }
func BrowserSocket() string { return filepath.Join(RuntimeDir(), "browser.sock") }

// SafariReport is where the sandboxed Safari extension leaves its latest report.
// It has a folder of its own, the only one the extension can write to.
func SafariReport() string { return filepath.Join(RuntimeDir(), "safari", "report.json") }
func ClaudeState() string  { return filepath.Join(RuntimeDir(), "claude.json") }

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [20]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}

// EnsureDir creates dir (and parents) with mode 0700.
func EnsureDir(dir string) error { return os.MkdirAll(dir, 0o700) }

// Expand resolves a leading "~/" (or a lone "~") against the home directory,
// so paths written in config.toml as "~/.config/..." work.
func Expand(p string) string {
	if p == "~" {
		return home()
	}
	if len(p) >= 2 && p[0] == '~' && p[1] == '/' {
		return filepath.Join(home(), p[2:])
	}
	return p
}

// SeenApps is the local record of focused window classes (never sent).
func SeenApps() string { return filepath.Join(StateDir(), "seen-apps.json") }
