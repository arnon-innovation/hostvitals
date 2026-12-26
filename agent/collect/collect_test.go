package collect

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// first and second are readings of the same server, five seconds apart.
var first = map[string]string{
	"proc/stat":                 "cpu  1000 0 500 8000 500 0 0 0 0 0\ncpu0 500 0 250 4000 250 0 0 0 0 0\ncpu1 500 0 250 4000 250 0 0 0 0 0\nintr 1\n",
	"proc/meminfo":              "MemTotal:        8000000 kB\nMemFree:          100000 kB\nMemAvailable:    5000000 kB\nSwapTotal:       1000000 kB\nSwapFree:         750000 kB\n",
	"proc/loadavg":              "0.54 0.63 0.92 2/270 8\n",
	"proc/net/dev":              "Inter-|   Receive  |  Transmit\n face |bytes packets errs drop fifo frame compressed multicast|bytes packets\n    lo: 999 0 0 0 0 0 0 0 999 0 0 0 0 0 0 0\n  eth0: 10000 1 0 0 0 0 0 0 2000 1 0 0 0 0 0 0\neth0:1:77 1 0 0 0 0 0 0 88 1 0 0 0 0 0 0\n",
	"proc/diskstats":            " 253 0 vda 10 0 100 5 20 0 200 5 0 0 0\n 253 1 vda1 10 0 100 5 20 0 200 5 0 0 0\n 7 0 loop0 9 0 900 0 0 0 0 0 0 0 0\n 252 0 dm-0 9 0 900 0 0 0 0 0 0 0 0\n 259 0 nvme0n1 1 0 8 0 1 0 16 0 0 0 0\n 2 0 fd0 0 0 0 0 0 0 0 0 0 0 0\n 11 0 sr0 9 0 9 0 0 0 0 0 0 0 0\n",
	"proc/filesystems":          "nodev\tsysfs\nnodev\ttmpfs\nnodev\toverlay\nnodev\tnfs4\nnodev\tzfs\n\text4\n\tsquashfs\n\tbtrfs\n",
	"proc/self/mountinfo":       mounts,
	"proc/uptime":               "250516.78 900000.00\n",
	"proc/sys/kernel/hostname":  "web-1\n",
	"proc/sys/kernel/osrelease": "6.8.0-117-generic\n",
	"etc/os-release":            "NAME=\"Ubuntu\"\nPRETTY_NAME=\"Ubuntu 24.04.3 LTS\"\n",
}

const mounts = `22 1 253:1 /srv /srv/bind rw - ext4 /dev/vda1 rw
23 1 253:1 / / rw,relatime shared:1 - ext4 /dev/vda1 rw
24 1 253:2 / /mnt/my\040disk rw - ext4 /dev/vdb rw
25 1 0:5 / /run rw - tmpfs tmpfs rw
26 1 7:0 / /snap/core/1 ro - squashfs /dev/loop0 ro
27 1 0:9 / /nfs rw - nfs4 server:/x rw
28 1 0:10 / /tank rw - zfs tank rw
29 1 0:11 /@home /home rw - btrfs /dev/vdc rw
30 1 0:12 /@ /data rw - btrfs /dev/vdc rw
31 1 253:9 / /secret rw - ext4 /dev/vdd rw
`

var second = map[string]string{
	"proc/stat":      "cpu  1100 0 600 8700 600 0 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0 0 0\ncpu1 0 0 0 0 0 0 0 0 0 0\n",
	"proc/net/dev":   "  eth0: 60000 1 0 0 0 0 0 0 2500 1 0 0 0 0 0 0\n  eth1: 5 1 0 0 0 0 0 0 5 1 0 0 0 0 0 0\n",
	"proc/diskstats": " 253 0 vda 10 0 100 5 20 0 1200 5 0 0 0\n",
}

func write(t *testing.T, root string, files map[string]string) {
	t.Helper()
	for path, text := range files {
		path = filepath.Join(root, path)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

func fakeServer(t *testing.T) *Collector {
	t.Helper()
	root := t.TempDir()
	write(t, root, first)
	os.MkdirAll(filepath.Join(root, "sys/block"), 0o755)
	for name, target := range map[string]string{
		"vda":     "../devices/pci0000:00/virtio1/block/vda",
		"loop0":   "../devices/virtual/block/loop0",
		"fd0":     "../devices/platform/floppy.0/block/fd0",
		"sr0":     "../devices/pci0000:00/ata2/host1/block/sr0",
		"dm-0":    "../devices/virtual/block/dm-0",
		"nvme0n1": "../devices/virtual/nvme-subsystem/nvme-subsys0/nvme0n1",
	} {
		if err := os.Symlink(target, filepath.Join(root, "sys/block", name)); err != nil {
			t.Fatal(err)
		}
	}
	clock := time.Date(2026, 12, 27, 3, 15, 0, 0, time.UTC)
	return &Collector{
		version: "1.2.3",
		waiting: map[string]chan spaceResult{},
		root:    root,
		now:     func() time.Time { clock = clock.Add(Interval); return clock },
		statfs: func(path string) (space, error) {
			if path == "/secret" {
				return space{}, errors.New("permission denied")
			}
			return space{total: 1050, used: 300, available: 700}, nil
		},
	}
}

func asJSON(t *testing.T, value any) string {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func expect(t *testing.T, name string, value any, want string) {
	t.Helper()
	if got := asJSON(t, value); got != want {
		t.Errorf("%s\n got %s\nwant %s", name, got, want)
	}
}

func TestFirstReading(t *testing.T) {
	c := fakeServer(t)
	c.Update()
	s := c.Snapshot()

	expect(t, "cpu", s.CPU, `{"usedRatio":null,"cores":2}`)
	expect(t, "memory", s.Memory, `{"totalBytes":8192000000,"availableBytes":5120000000,"usedRatio":0.375,"swapTotalBytes":1024000000,"swapUsedBytes":256000000}`)
	expect(t, "load", s.Load, `{"avg1":0.54,"avg5":0.63,"avg15":0.92}`)
	expect(t, "network", s.Network, `[{"interface":"eth0","receiveBytesTotal":10000,"transmitBytesTotal":2000,"receiveBytesPerSecond":null,"transmitBytesPerSecond":null},`+
		`{"interface":"eth0:1","receiveBytesTotal":77,"transmitBytesTotal":88,"receiveBytesPerSecond":null,"transmitBytesPerSecond":null}]`)
	expect(t, "io", s.IO, `[{"device":"vda","readBytesTotal":51200,"writeBytesTotal":102400,"readBytesPerSecond":null,"writeBytesPerSecond":null},`+
		`{"device":"nvme0n1","readBytesTotal":4096,"writeBytesTotal":8192,"readBytesPerSecond":null,"writeBytesPerSecond":null}]`)
}

func TestDisksListsEachRealDeviceOnce(t *testing.T) {
	c := fakeServer(t)
	c.Update()
	var got []string
	for _, disk := range c.Snapshot().Disks {
		got = append(got, disk.Device+" "+disk.Mount)
	}
	want := []string{"/dev/vda1 /", "/dev/vdb /mnt/my disk", "tank /tank", "/dev/vdc /home", "/dev/vdd /secret"}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %q, want %q", got, want)
	}
	expect(t, "root disk", c.Snapshot().Disks[0], `{"mount":"/","device":"/dev/vda1","filesystem":"ext4","totalBytes":1050,"usedBytes":300,"availableBytes":700,"usedRatio":0.3}`)
	expect(t, "unreadable disk", c.Snapshot().Disks[4], `{"mount":"/secret","device":"/dev/vdd","filesystem":"ext4","totalBytes":null,"usedBytes":null,"availableBytes":null,"usedRatio":null}`)
}

func TestSlowDiskDoesNotHoldUpOtherValues(t *testing.T) {
	c := fakeServer(t)
	healthy, release := c.statfs, make(chan struct{})
	var asked atomic.Int32
	c.statfs = func(path string) (space, error) {
		if path == "/mnt/my disk" {
			asked.Add(1)
			<-release
		}
		return healthy(path)
	}
	start := time.Now()
	for range 5 {
		c.Update()
	}
	if took := time.Since(start); took > 2*time.Second {
		t.Errorf("five readings took %v", took)
	}
	s := c.Snapshot()
	if s.Disks[1].TotalBytes != nil || s.Disks[0].TotalBytes == nil || s.Load.Avg1 == nil {
		t.Errorf("only the slow disk should be null: %s", asJSON(t, s))
	}
	if asked.Load() != 1 {
		t.Errorf("the slow disk was asked %d times", asked.Load())
	}

	close(release)
	time.Sleep(50 * time.Millisecond)
	c.Update()
	if c.Snapshot().Disks[1].TotalBytes == nil {
		t.Error("the disk should be back")
	}
}

func TestSecondReadingAddsRates(t *testing.T) {
	c := fakeServer(t)
	c.Update()
	write(t, c.root, second)
	c.Update()
	s := c.Snapshot()

	expect(t, "cpu", s.CPU, `{"usedRatio":0.2,"cores":2}`) // 200 of 1000 ticks
	expect(t, "network", s.Network, `[{"interface":"eth0","receiveBytesTotal":60000,"transmitBytesTotal":2500,"receiveBytesPerSecond":10000,"transmitBytesPerSecond":100},`+
		`{"interface":"eth1","receiveBytesTotal":5,"transmitBytesTotal":5,"receiveBytesPerSecond":null,"transmitBytesPerSecond":null}]`)
	expect(t, "io", s.IO, `[{"device":"vda","readBytesTotal":51200,"writeBytesTotal":614400,"readBytesPerSecond":0,"writeBytesPerSecond":102400}]`)
}

func TestCountersThatRestartGiveNoRate(t *testing.T) {
	c := fakeServer(t)
	write(t, c.root, second)
	c.Update()
	write(t, c.root, first)
	c.Update()
	s := c.Snapshot()
	if s.CPU.UsedRatio != nil || s.Network[0].ReceiveBytesPerSecond != nil || s.IO[0].WriteBytesPerSecond != nil {
		t.Errorf("expected nil, got %s", asJSON(t, s))
	}
}

func TestInfo(t *testing.T) {
	info := fakeServer(t).Info()
	info.Architecture = "any"
	expect(t, "info", info, `{"hostname":"web-1","os":"Ubuntu 24.04.3 LTS","kernel":"6.8.0-117-generic","architecture":"any","uptimeSeconds":250516,"agentVersion":"1.2.3"}`)
}

// Each case damages one thing and lists the only values that may become null.
func TestOneMissingValueDoesNotAffectOthers(t *testing.T) {
	remove := func(path string) func(*testing.T, string) {
		return func(t *testing.T, root string) {
			if err := os.RemoveAll(filepath.Join(root, path)); err != nil {
				t.Fatal(err)
			}
		}
	}
	replace := func(path, from, to string) func(*testing.T, string) {
		return func(t *testing.T, root string) {
			changed := strings.ReplaceAll(first[path], from, to)
			if changed == first[path] {
				t.Fatalf("%q is not in %s", from, path)
			}
			write(t, root, map[string]string{path: changed})
		}
	}
	line := func(path, start string) func(*testing.T, string) {
		text := first[path]
		at := strings.Index(text, start)
		end := at + strings.Index(text[at:], "\n") + 1
		return replace(path, text[at:end], "")
	}

	cases := map[string]struct {
		damage func(*testing.T, string)
		lost   []string
	}{
		"no stat":            {remove("proc/stat"), []string{"cpu.cores", "cpu.usedRatio"}},
		"broken cpu line":    {replace("proc/stat", "cpu  1000", "cpu  x"), []string{"cpu.usedRatio"}},
		"no meminfo":         {remove("proc/meminfo"), []string{"memory.availableBytes", "memory.swapTotalBytes", "memory.swapUsedBytes", "memory.totalBytes", "memory.usedRatio"}},
		"no MemTotal":        {line("proc/meminfo", "MemTotal"), []string{"memory.totalBytes", "memory.usedRatio"}},
		"no MemAvailable":    {line("proc/meminfo", "MemAvailable"), []string{"memory.availableBytes", "memory.usedRatio"}},
		"no SwapTotal":       {line("proc/meminfo", "SwapTotal"), []string{"memory.swapTotalBytes", "memory.swapUsedBytes"}},
		"no SwapFree":        {line("proc/meminfo", "SwapFree"), []string{"memory.swapUsedBytes"}},
		"no loadavg":         {remove("proc/loadavg"), []string{"load.avg1", "load.avg15", "load.avg5"}},
		"short loadavg":      {replace("proc/loadavg", " 0.92 2/270 8", ""), []string{"load.avg15"}},
		"broken loadavg":     {replace("proc/loadavg", "0.63", "NaN"), []string{"load.avg5"}},
		"no net/dev":         {remove("proc/net/dev"), []string{"network"}},
		"no diskstats":       {remove("proc/diskstats"), []string{"io"}},
		"no sys/block":       {remove("sys/block"), []string{"io"}},
		"no mountinfo":       {remove("proc/self/mountinfo"), []string{"disks"}},
		"no filesystems":     {remove("proc/filesystems"), []string{"disks"}},
		"no hostname":        {remove("proc/sys/kernel/hostname"), []string{"info.hostname"}},
		"no osrelease":       {remove("proc/sys/kernel/osrelease"), []string{"info.kernel"}},
		"no os-release":      {remove("etc/os-release"), []string{"info.os"}},
		"no uptime":          {remove("proc/uptime"), []string{"info.uptimeSeconds"}},
		"nothing at all":     {remove("."), nil},
		"empty mount table":  {replace("proc/self/mountinfo", mounts, "garbage\n"), []string{}},
		"unreadable traffic": {replace("proc/net/dev", "10000 1", "x 1"), []string{"network[0].receiveBytesPerSecond", "network[0].receiveBytesTotal"}},
	}

	healthy := nulls(t, fakeServer(t))
	for name, test := range cases {
		t.Run(name, func(t *testing.T) {
			c := fakeServer(t)
			test.damage(t, c.root)
			lost := nulls(t, c)
			for path := range healthy {
				delete(lost, path)
			}
			if test.lost == nil {
				return // only checks that nothing panics
			}
			want := map[string]bool{}
			for _, path := range test.lost {
				want[path] = true
			}
			if !reflect.DeepEqual(lost, want) {
				t.Errorf("lost %v, want %v", lost, want)
			}
		})
	}
}

// nulls takes two readings, so that rates have values, and returns what is null.
func nulls(t *testing.T, c *Collector) map[string]bool {
	t.Helper()
	c.Update()
	// CPU time has to move forward for there to be a ratio.
	if text, ok := c.readFile("proc/stat"); ok {
		write(t, c.root, map[string]string{"proc/stat": strings.Replace(text, " 8000 ", " 8100 ", 1)})
	}
	c.Update()
	s := c.Snapshot()
	data := asJSON(t, map[string]any{
		"cpu": s.CPU, "memory": s.Memory, "load": s.Load, "disks": s.Disks, "network": s.Network, "io": s.IO, "info": c.Info(),
	})
	var tree map[string]any
	if err := json.Unmarshal([]byte(data), &tree); err != nil {
		t.Fatal(err)
	}
	found := map[string]bool{}
	var walk func(path string, node any)
	walk = func(path string, node any) {
		switch node := node.(type) {
		case nil:
			found[path] = true
		case map[string]any:
			for name, child := range node {
				walk(strings.TrimPrefix(path+"."+name, "."), child)
			}
		case []any:
			for i, child := range node {
				walk(path+"["+string(rune('0'+i))+"]", child)
			}
		}
	}
	walk("", tree)
	return found
}
