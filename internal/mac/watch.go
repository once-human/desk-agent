//go:build darwin

package mac

import (
	"context"
	"sync"
	"time"

	"github.com/once-human/desk-agent/internal/idle"
	"github.com/once-human/desk-agent/internal/mpris"
	"github.com/once-human/desk-agent/internal/sample"
)

// idleTracker turns "seconds since the last input" into the same threshold
// events the Wayland protocol gives on Linux.
type idleTracker struct {
	thresholds []time.Duration // ascending
	fired      int
}

func (t *idleTracker) step(idleFor time.Duration, emit func(idle.Event)) {
	if t.fired > 0 && idleFor < t.thresholds[0] {
		t.fired = 0
		emit(idle.Event{Idle: false})
	}
	for t.fired < len(t.thresholds) && idleFor >= t.thresholds[t.fired] {
		emit(idle.Event{Idle: true, Threshold: t.thresholds[t.fired]})
		t.fired++
	}
}

// WatchIdle checks for input every five seconds, or every two while you are
// away so that coming back shows quickly.
func WatchIdle(ctx context.Context, thresholds []time.Duration, onEvent func(idle.Event)) {
	t := idleTracker{thresholds: thresholds}
	for {
		t.step(time.Duration(IdleSeconds()*float64(time.Second)), onEvent)
		wait := 5 * time.Second
		if t.fired > 0 {
			wait = 2 * time.Second
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

// WatchLid reports the lid now and whenever it changes.
func WatchLid(ctx context.Context, onLid func(closed bool)) {
	last := LidAway()
	onLid(last)
	tick := time.NewTicker(5 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			if v := LidAway(); v != last {
				last = v
				onLid(v)
			}
		}
	}
}

// Media reports what's playing. Music and Spotify announce their own changes.
// Browsers don't, so a YouTube tab is known only from the browser extension.
type Media struct {
	OnMedia func(*sample.Media)

	mu      sync.Mutex
	tracker *mpris.Tracker
}

func NewMedia(onMedia func(*sample.Media)) *Media {
	m := &Media{OnMedia: onMedia, tracker: mpris.NewTracker()}
	Set(Handlers{Player: m.player})
	return m
}

func (m *Media) player(p Player) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if p.Status != "Playing" && p.Status != "Paused" {
		m.send(m.tracker.Remove(p.ID))
		return
	}
	m.send(m.tracker.Update(mpris.Player{Bus: p.ID, ID: p.ID, Status: p.Status, Title: p.Title, Artist: p.Artist}))
}

// SetYouTubeAudible is the extension saying a normal YouTube tab makes sound.
func (m *Media) SetYouTubeAudible(on bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if on {
		m.send(m.tracker.Update(mpris.Player{Bus: "browser", ID: "browser", Browser: true, YouTube: true, Status: "Playing"}))
	} else {
		m.send(m.tracker.Remove("browser"))
	}
}

func (m *Media) send(s *sample.Media) {
	if s != nil {
		s.Videos = nil // macOS doesn't say when one video ends and the next begins
	}
	m.OnMedia(s)
}

func (m *Media) Run(ctx context.Context) error { <-ctx.Done(); return nil }
