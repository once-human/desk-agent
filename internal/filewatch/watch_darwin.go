// Package filewatch says when one file is written or replaced, without polling.
package filewatch

import (
	"path/filepath"
	"sync"
	"time"

	"golang.org/x/sys/unix"
)

// Watch signals whenever something in path's directory is added, replaced
// or removed, using kqueue. The channel closes when watching stops.
func Watch(path string) (<-chan struct{}, func(), error) {
	dir, err := unix.Open(filepath.Dir(path), unix.O_EVTONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil, nil, err
	}
	kq, err := unix.Kqueue()
	if err != nil {
		unix.Close(dir)
		return nil, nil, err
	}
	var ev unix.Kevent_t
	unix.SetKevent(&ev, dir, unix.EVFILT_VNODE, unix.EV_ADD|unix.EV_CLEAR)
	ev.Fflags = unix.NOTE_WRITE | unix.NOTE_DELETE | unix.NOTE_RENAME
	if _, err := unix.Kevent(kq, []unix.Kevent_t{ev}, nil, nil); err != nil {
		unix.Close(kq)
		unix.Close(dir)
		return nil, nil, err
	}
	events, done := make(chan struct{}, 1), make(chan struct{})
	go func() {
		defer close(events)
		defer unix.Close(dir)
		defer unix.Close(kq)
		got := make([]unix.Kevent_t, 1)
		wait := unix.NsecToTimespec(int64(30 * time.Second))
		for {
			n, err := unix.Kevent(kq, nil, got, &wait)
			select {
			case <-done:
				return
			default:
			}
			if err != nil && err != unix.EINTR {
				return
			}
			if n > 0 {
				select {
				case events <- struct{}{}:
				default:
				}
			}
		}
	}()
	var once sync.Once
	return events, func() { once.Do(func() { close(done) }) }, nil
}
