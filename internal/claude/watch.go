package claude

import (
	"context"
	"os"
	"time"

	"github.com/once-human/desk-agent/internal/filewatch"
)

// Watcher calls OnChange whenever the hook state file changes, and again when
// "working" expires on its own (no stop event within Window). The file is
// watched, not polled, so it costs nothing while Claude Code is not in use.
type Watcher struct {
	Path     string
	OnChange func(working bool, cwd string)
	Now      func() time.Time
}

// Run blocks until ctx ends. The state directory must exist.
func (w *Watcher) Run(ctx context.Context) error {
	if w.Now == nil {
		w.Now = time.Now
	}
	events, stop, err := filewatch.Watch(w.Path)
	if err != nil {
		return err
	}
	defer stop()

	var timer *time.Timer
	var timerC <-chan time.Time
	evaluate := func() {
		working, cwd, expires := Read(w.Path).Evaluate(w.Now())
		w.OnChange(working, cwd)
		if timer != nil {
			timer.Stop()
			timer, timerC = nil, nil
		}
		if working {
			timer = time.NewTimer(time.Until(expires) + 100*time.Millisecond)
			timerC = timer.C
		}
	}
	evaluate()
	for {
		select {
		case <-ctx.Done():
			return nil
		case _, ok := <-events:
			if !ok {
				if ctx.Err() != nil {
					return nil
				}
				return os.ErrClosed
			}
			evaluate()
		case <-timerC:
			evaluate()
		}
	}
}
