package collect

import (
	"errors"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type space struct{ total, used, available uint64 }

func statfs(path string) (space, error) {
	var stat syscall.Statfs_t
	if err := syscall.Statfs(path, &stat); err != nil {
		return space{}, err
	}
	block := uint64(stat.Frsize)
	return space{
		total:     stat.Blocks * block,
		used:      (stat.Blocks - stat.Bfree) * block,
		available: stat.Bavail * block,
	}, nil
}

type mount struct {
	root, path, filesystem, device string
}

// images are read-only and always full, such as the ones snap mounts.
var images = map[string]bool{"squashfs": true, "iso9660": true, "udf": true, "erofs": true}

func (c *Collector) readDisks() []Disk {
	mounts, ok := c.readFile("proc/self/mountinfo")
	if !ok {
		return nil
	}
	types, ok := c.readFile("proc/filesystems")
	if !ok {
		return nil
	}

	// The kernel marks filesystems with no disk of their own as "nodev". That
	// covers tmpfs and overlay, and also network filesystems, which could make
	// the agent hang when their server is down. ZFS is marked too, but is real.
	virtual := map[string]bool{}
	for line := range strings.Lines(types) {
		if name, found := strings.CutPrefix(strings.TrimSpace(line), "nodev"); found {
			virtual[strings.TrimSpace(name)] = true
		}
	}
	delete(virtual, "zfs")

	var devices []string
	chosen := map[string]mount{}
	for line := range strings.Lines(mounts) {
		m, ok := parseMount(line)
		if !ok || virtual[m.filesystem] || images[m.filesystem] {
			continue
		}
		current, seen := chosen[m.device]
		if !seen {
			devices = append(devices, m.device)
		}
		if !seen || isBetter(m, current) {
			chosen[m.device] = m
		}
	}

	disks := make([]Disk, 0, len(devices))
	for _, device := range devices {
		m := chosen[device]
		disk := Disk{Mount: m.path, Device: m.device, Filesystem: m.filesystem}
		if s, err := c.space(m.path); err == nil {
			disk.TotalBytes, disk.UsedBytes, disk.AvailableBytes = &s.total, &s.used, &s.available
			if s.used+s.available > 0 {
				disk.UsedRatio = ratio(float64(s.used) / float64(s.used+s.available))
			}
		}
		disks = append(disks, disk)
	}
	return disks
}

type spaceResult struct {
	space space
	err   error
}

var errSlowDisk = errors.New("the disk did not answer in time")

// space gives a disk one second to answer. A failing disk can block for minutes,
// and must not hold up the other values. No new question is sent to it until it
// has answered the last one.
func (c *Collector) space(path string) (space, error) {
	if answer, waiting := c.waiting[path]; waiting {
		select {
		case result := <-answer:
			delete(c.waiting, path)
			return result.space, result.err
		default:
			return space{}, errSlowDisk
		}
	}

	answer := make(chan spaceResult, 1)
	go func() {
		s, err := c.statfs(path)
		answer <- spaceResult{s, err}
	}()
	select {
	case result := <-answer:
		return result.space, result.err
	case <-time.After(time.Second):
		c.waiting[path] = answer
		return space{}, errSlowDisk
	}
}

// isBetter picks the mount that shows the whole device, then the shortest path.
func isBetter(a, b mount) bool {
	if (a.root == "/") != (b.root == "/") {
		return a.root == "/"
	}
	return len(a.path) < len(b.path)
}

// parseMount reads a line of mountinfo:
//
//	36 35 98:0 /root /mount options [optional fields] - filesystem device options
func parseMount(line string) (mount, bool) {
	left, right, found := strings.Cut(line, " - ")
	before, after := strings.Fields(left), strings.Fields(right)
	if !found || len(before) < 5 || len(after) < 2 {
		return mount{}, false
	}
	return mount{
		root:       unescape(before[3]),
		path:       unescape(before[4]),
		filesystem: after[0],
		device:     unescape(after[1]),
	}, true
}

// unescape turns the kernel's \040 style codes back into characters.
func unescape(text string) string {
	var out strings.Builder
	for i := 0; i < len(text); i++ {
		if text[i] == '\\' && i+3 < len(text) {
			if code, err := strconv.ParseUint(text[i+1:i+4], 8, 8); err == nil {
				out.WriteByte(byte(code))
				i += 3
				continue
			}
		}
		out.WriteByte(text[i])
	}
	return out.String()
}
