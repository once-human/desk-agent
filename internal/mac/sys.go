//go:build darwin

package mac

import (
	"os"
	"sync"
	"time"

	"golang.org/x/sys/unix"

	"github.com/once-human/desk-agent/internal/sample"
)

// Sys turns the raw counters into the sample's load reading. CPU figures are
// rates since the previous reading.
type Sys struct {
	mu       sync.Mutex
	last     Load
	lastSelf uint64
	lastAt   time.Time
	lastCPU  float64
	guiMB    float64
	guiAt    time.Time
}

const gb = 1 << 30

func (r *Sys) Read() *sample.Sys {
	r.mu.Lock()
	defer r.mu.Unlock()
	l, ok := ReadLoad()
	if !ok || l.MemTotal == 0 {
		return nil
	}
	now := time.Now()
	s := &sample.Sys{
		CPU:     cpuPercent(r.last, l),
		Mem:     int(float64(l.MemUsed)/float64(l.MemTotal)*100 + 0.5),
		MemGB:   round1(float64(l.MemUsed) / gb),
		TotalGB: round1(float64(l.MemTotal) / gb),
		SwapGB:  round1(float64(l.SwapUsed) / gb), SwapTotalGB: round1(float64(l.SwapTotal) / gb),
		AgentMB: round1(float64(Footprint(os.Getpid())) / (1 << 20)),
	}
	r.last = l
	// The agent's own CPU is measured over at least ten seconds, so an extra
	// sample right after another doesn't turn a few milliseconds into a spike.
	self := SelfCPU()
	if secs := now.Sub(r.lastAt).Seconds(); r.lastAt.IsZero() {
		r.lastSelf, r.lastAt = self, now
	} else if secs >= 10 {
		r.lastCPU = round1(float64(self-r.lastSelf) / 1e9 / secs * 100)
		r.lastSelf, r.lastAt = self, now
	}
	s.AgentCPU = r.lastCPU
	if tv, err := unix.SysctlTimeval("kern.boottime"); err == nil {
		s.UptimeH = round1(now.Sub(time.Unix(tv.Sec, 0)).Hours())
	}
	if now.Sub(r.guiAt) > 5*time.Minute {
		r.guiMB, r.guiAt = round1(float64(NamedFootprint("Desk Agent"))/(1<<20)), now
	}
	s.GuiMB = r.guiMB
	return s
}

// cpuPercent is the busy share between two readings, 0 for the first one.
func cpuPercent(a, b Load) int {
	if a.CPUTotal == 0 || b.CPUTotal <= a.CPUTotal || b.CPUIdle < a.CPUIdle {
		return 0
	}
	v := int((1-float64(b.CPUIdle-a.CPUIdle)/float64(b.CPUTotal-a.CPUTotal))*100 + 0.5)
	return max(0, min(100, v))
}

func round1(v float64) float64 { return float64(int(v*10+0.5)) / 10 }
