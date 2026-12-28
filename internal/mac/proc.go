//go:build darwin

package mac

import (
	"encoding/json"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"golang.org/x/sys/unix"

	"github.com/once-human/desk-agent/internal/gitrepo"
)

// Protected reports whether looking inside dir would make macOS ask you for
// permission (Desktop, Documents, Downloads, other apps' data, other disks).
// Repositories there are simply not reported.
func Protected(dir string) bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return true
	}
	for _, p := range []string{"Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures"} {
		if under(dir, filepath.Join(home, p)) {
			return true
		}
	}
	return under(dir, "/Volumes")
}

func under(dir, root string) bool {
	return dir == root || strings.HasPrefix(dir, root+string(filepath.Separator))
}

type proc struct {
	pid, ppid int
	start     int64 // microseconds
}

func processes() []proc {
	ks, err := unix.SysctlKinfoProcSlice("kern.proc.all")
	if err != nil {
		return nil
	}
	out := make([]proc, 0, len(ks))
	for i := range ks {
		k := &ks[i]
		out = append(out, proc{int(k.Proc.P_pid), int(k.Eproc.Ppid), k.Proc.P_starttime.Sec*1_000_000 + int64(k.Proc.P_starttime.Usec)})
	}
	return out
}

// descendants returns pid's process and everything below it, newest first.
func descendants(all []proc, pid, limit int) []proc {
	kids := map[int][]proc{}
	var out []proc
	for _, p := range all {
		kids[p.ppid] = append(kids[p.ppid], p)
		if p.pid == pid {
			out = append(out, p)
		}
	}
	for i := 0; i < len(out) && len(out) < limit; i++ {
		if out[i].pid != 0 {
			out = append(out, kids[out[i].pid]...)
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].start > out[j].start })
	return out
}

// RepoFor returns the repository name for the app with this pid: the most
// recently started process under it that is inside a repository (the shell you
// just opened). For VS Code it falls back to the folder of its last active
// window. Only the name is returned, never a path.
func RepoFor(bundle string, pid int, editor bool) string {
	for _, p := range descendants(processes(), pid, 256) {
		if r := gitrepo.Name(Cwd(p.pid)); r != "" {
			return r
		}
	}
	if editor && bundle == "com.microsoft.vscode" {
		if dir, err := os.UserConfigDir(); err == nil {
			return gitrepo.Name(codeFolder(filepath.Join(dir, "Code/User/globalStorage/storage.json")))
		}
	}
	return ""
}

// codeFolder reads the folder of VS Code's last active window.
func codeFolder(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	var s struct {
		WindowsState struct {
			LastActiveWindow struct {
				Folder string `json:"folder"`
			} `json:"lastActiveWindow"`
		} `json:"windowsState"`
	}
	if json.Unmarshal(b, &s) != nil {
		return ""
	}
	u, err := url.Parse(s.WindowsState.LastActiveWindow.Folder)
	if err != nil || u.Scheme != "file" {
		return ""
	}
	return u.Path
}

// NamedFootprint is the memory of a running program by executable name, in bytes.
func NamedFootprint(name string) uint64 {
	ks, err := unix.SysctlKinfoProcSlice("kern.proc.uid", os.Getuid())
	if err != nil {
		return 0
	}
	var sum uint64
	for i := range ks {
		if unix.ByteSliceToString(ks[i].Proc.P_comm[:]) == name {
			sum += Footprint(int(ks[i].Proc.P_pid))
		}
	}
	return sum
}
