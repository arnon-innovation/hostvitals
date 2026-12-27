// Package collect reads the state of a Linux server straight from the kernel.
//
// It never runs another program. A value that cannot be read is nil, and does
// not affect the others.
package collect

import (
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"time"
)

// Interval is the time between two readings. CPU use and per-second values
// describe what happened between them.
const Interval = 5 * time.Second

type Info struct {
	Hostname      *string `json:"hostname"`
	OS            *string `json:"os"`
	Kernel        *string `json:"kernel"`
	Architecture  string  `json:"architecture"`
	UptimeSeconds *uint64 `json:"uptimeSeconds"`
	AgentVersion  string  `json:"agentVersion"`
}

// Snapshot holds one reading. A nil list could not be read. An empty list means
// there is nothing to report.
type Snapshot struct {
	CollectedAt time.Time
	CPU         CPU
	Memory      Memory
	Load        Load
	Disks       []Disk
	Network     []Interface
	IO          []Device
}

type CPU struct {
	UsedRatio *float64 `json:"usedRatio"`
	Cores     *uint64  `json:"cores"`
}

type Memory struct {
	TotalBytes     *uint64  `json:"totalBytes"`
	AvailableBytes *uint64  `json:"availableBytes"`
	UsedRatio      *float64 `json:"usedRatio"`
	SwapTotalBytes *uint64  `json:"swapTotalBytes"`
	SwapUsedBytes  *uint64  `json:"swapUsedBytes"`
}

type Load struct {
	Avg1  *float64 `json:"avg1"`
	Avg5  *float64 `json:"avg5"`
	Avg15 *float64 `json:"avg15"`
}

type Disk struct {
	Mount          string   `json:"mount"`
	Device         string   `json:"device"`
	Filesystem     string   `json:"filesystem"`
	TotalBytes     *uint64  `json:"totalBytes"`
	UsedBytes      *uint64  `json:"usedBytes"`
	AvailableBytes *uint64  `json:"availableBytes"`
	UsedRatio      *float64 `json:"usedRatio"`
}

type Interface struct {
	Name                   string   `json:"interface"`
	ReceiveBytesTotal      *uint64  `json:"receiveBytesTotal"`
	TransmitBytesTotal     *uint64  `json:"transmitBytesTotal"`
	ReceiveBytesPerSecond  *float64 `json:"receiveBytesPerSecond"`
	TransmitBytesPerSecond *float64 `json:"transmitBytesPerSecond"`
}

type Device struct {
	Name                string   `json:"device"`
	ReadBytesTotal      *uint64  `json:"readBytesTotal"`
	WriteBytesTotal     *uint64  `json:"writeBytesTotal"`
	ReadBytesPerSecond  *float64 `json:"readBytesPerSecond"`
	WriteBytesPerSecond *float64 `json:"writeBytesPerSecond"`
}

// Collector keeps the latest reading. Requests are answered from it, so many
// requests cost no more than a few.
type Collector struct {
	version string
	root    string // "/" except in tests
	statfs  func(path string) (space, error)
	now     func() time.Time

	mu       sync.RWMutex
	snapshot Snapshot
	ticks    *cpuTicks
	waiting  map[string]chan spaceResult // disks that have not answered yet
}

func New(version string) *Collector {
	return &Collector{version: version, root: "/", statfs: statfs, now: time.Now, waiting: map[string]chan spaceResult{}}
}

// Run takes a reading every Interval until stop is closed.
func (c *Collector) Run(stop <-chan struct{}) {
	ticker := time.NewTicker(Interval)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			c.Update()
		case <-stop:
			return
		}
	}
}

// Update takes one reading. Only one may run at a time.
func (c *Collector) Update() {
	previous := c.Snapshot()

	next := Snapshot{CollectedAt: c.now()}
	cpu, ticks := c.readCPU()
	next.CPU = cpu
	next.Memory = c.readMemory()
	next.Load = c.readLoad()
	next.Disks = c.readDisks()
	next.Network = c.readNetwork()
	next.IO = c.readIO()

	next.CPU.UsedRatio = usedBetween(c.ticks, ticks)
	c.ticks = ticks
	if !previous.CollectedAt.IsZero() {
		addRates(previous, &next)
	}

	c.mu.Lock()
	c.snapshot = next
	c.mu.Unlock()
}

// Snapshot returns the latest reading. The caller must not change it.
func (c *Collector) Snapshot() Snapshot {
	c.mu.RLock()
	defer c.mu.RUnlock()
	return c.snapshot
}

func (c *Collector) Info() Info {
	return Info{
		Hostname:      c.readLine("proc/sys/kernel/hostname"),
		OS:            c.readOSName(),
		Kernel:        c.readLine("proc/sys/kernel/osrelease"),
		Architecture:  runtime.GOARCH,
		UptimeSeconds: c.readUptime(),
		AgentVersion:  c.version,
	}
}

func addRates(previous Snapshot, next *Snapshot) {
	seconds := next.CollectedAt.Sub(previous.CollectedAt).Seconds()

	network := make(map[string]Interface, len(previous.Network))
	for _, row := range previous.Network {
		network[row.Name] = row
	}
	for i := range next.Network {
		row := &next.Network[i]
		before := network[row.Name]
		row.ReceiveBytesPerSecond = rate(before.ReceiveBytesTotal, row.ReceiveBytesTotal, seconds)
		row.TransmitBytesPerSecond = rate(before.TransmitBytesTotal, row.TransmitBytesTotal, seconds)
	}

	devices := make(map[string]Device, len(previous.IO))
	for _, row := range previous.IO {
		devices[row.Name] = row
	}
	for i := range next.IO {
		row := &next.IO[i]
		before := devices[row.Name]
		row.ReadBytesPerSecond = rate(before.ReadBytesTotal, row.ReadBytesTotal, seconds)
		row.WriteBytesPerSecond = rate(before.WriteBytesTotal, row.WriteBytesTotal, seconds)
	}
}

func (c *Collector) readFile(path string) (string, bool) {
	data, err := os.ReadFile(filepath.Join(c.root, path))
	return string(data), err == nil
}
