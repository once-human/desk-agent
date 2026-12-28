//go:build darwin

package mac

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/once-human/desk-agent/internal/idle"
	"github.com/once-human/desk-agent/internal/sample"
)

func TestIdleTrackerMatchesTheProtocol(t *testing.T) {
	tr := idleTracker{thresholds: idle.Thresholds(180 * time.Second)}
	var st idle.State
	now := time.Now()
	n := 0
	step := func(s int) time.Duration {
		tr.step(time.Duration(s)*time.Second, func(e idle.Event) { n++; st.Apply(e, now.Add(time.Duration(s)*time.Second)) })
		return st.IdleFor(now.Add(time.Duration(s) * time.Second))
	}
	if d := step(4); d != 0 || n != 0 {
		t.Fatalf("active: %v after %d events", d, n)
	}
	if d := step(12); d != 10*time.Second {
		t.Fatalf("first threshold: %v", d)
	}
	if step(200); n != 3 {
		t.Fatalf("want 3 threshold events, got %d", n)
	}
	if d := step(1); d != 0 || n != 4 {
		t.Fatalf("back: %v after %d events", d, n)
	}
}

func TestReadings(t *testing.T) {
	if IdleSeconds() < 0 {
		t.Error("negative idle time")
	}
	l, ok := ReadLoad()
	if !ok || l.MemUsed == 0 || l.MemUsed > l.MemTotal {
		t.Errorf("load: %+v", l)
	}
	if mb := Footprint(os.Getpid()) >> 20; mb == 0 || mb > 1000 {
		t.Errorf("own footprint %d MB", mb)
	}
	if n, _, ok := AppInfo("com.apple.finder"); !ok || n == "" {
		t.Error("Finder not found")
	}
	if p, _, ok := Battery(); ok && (p < 0 || p > 100) {
		t.Errorf("battery %d", p)
	}
}

func TestRepoForNewestShell(t *testing.T) {
	dir, _ := filepath.EvalSymlinks(t.TempDir())
	repo := filepath.Join(dir, "my-repo")
	if err := os.MkdirAll(filepath.Join(repo, ".git"), 0o755); err != nil {
		t.Fatal(err)
	}
	c := exec.Command("/bin/sleep", "20")
	c.Dir = repo
	if err := c.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = c.Process.Kill(); _ = c.Wait() }()
	time.Sleep(100 * time.Millisecond)
	if r := RepoFor("com.apple.terminal", os.Getpid(), false); r != "my-repo" {
		t.Fatalf("got %q", r)
	}
}

func TestProtectedFolders(t *testing.T) {
	home, _ := os.UserHomeDir()
	for p, want := range map[string]bool{
		home + "/Documents/x": true, home + "/Desktop": true, home + "/Library/Containers/a": true, "/Volumes/USB/x": true,
		home + "/Developer/x": false, home + "/Documents2": false, "/tmp/x": false,
	} {
		if Protected(p) != want {
			t.Errorf("%s: want %v", p, want)
		}
	}
}

func TestCodeFolder(t *testing.T) {
	p := filepath.Join(t.TempDir(), "s.json")
	_ = os.WriteFile(p, []byte(`{"windowsState":{"lastActiveWindow":{"folder":"file:///Users/a/My%20Code"}}}`), 0o600)
	if d := codeFolder(p); d != "/Users/a/My Code" {
		t.Fatalf("got %q", d)
	}
}

func TestMedia(t *testing.T) {
	var got *sample.Media
	m := NewMedia(func(s *sample.Media) { got = s })
	m.player(Player{"music", "Playing", "Glass Hours", "Ostra"})
	if got == nil || got.Source != "music" || *got.Title != "Glass Hours" {
		t.Fatalf("music: %+v", got)
	}
	m.player(Player{ID: "music", Status: "Stopped"})
	if got != nil {
		t.Fatalf("stopped music still reported: %+v", got)
	}
	m.SetYouTubeAudible(true)
	if got == nil || got.Source != "youtube" || got.Title != nil || got.Videos != nil {
		t.Fatalf("youtube: %+v", got)
	}
	m.SetYouTubeAudible(false)
	if got != nil {
		t.Fatalf("silent youtube still reported: %+v", got)
	}
}
