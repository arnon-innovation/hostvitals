package collect

import (
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const sectorBytes = 512 // /proc/diskstats always counts 512-byte sectors

// discDrives are the kernel's major numbers for floppy and optical drives, which
// many virtual machines have without using them.
var discDrives = map[string]bool{"2": true, "11": true}

func (c *Collector) readLine(path string) *string {
	text, ok := c.readFile(path)
	text = strings.TrimSpace(text)
	if !ok || text == "" {
		return nil
	}
	return &text
}

func (c *Collector) readOSName() *string {
	for _, path := range []string{"etc/os-release", "usr/lib/os-release"} {
		text, _ := c.readFile(path)
		for line := range strings.Lines(text) {
			value, found := strings.CutPrefix(strings.TrimSpace(line), "PRETTY_NAME=")
			if value = strings.Trim(value, `"'`); found && value != "" {
				return &value
			}
		}
	}
	return nil
}

func (c *Collector) readUptime() *uint64 {
	text, _ := c.readFile("proc/uptime")
	seconds := parseFloat(field(strings.Fields(text), 0))
	if seconds == nil {
		return nil
	}
	whole := uint64(*seconds)
	return &whole
}

// cpuTicks counts CPU time since the server started, added up over all cores.
type cpuTicks struct{ total, idle uint64 }

func (c *Collector) readCPU() (CPU, *cpuTicks) {
	text, _ := c.readFile("proc/stat")
	var cpu CPU
	var ticks *cpuTicks
	var cores uint64
	for line := range strings.Lines(text) {
		fields := strings.Fields(line)
		switch {
		case len(fields) == 0 || !strings.HasPrefix(fields[0], "cpu"):
		case fields[0] == "cpu":
			ticks = parseTicks(fields[1:])
		default:
			cores++
		}
	}
	if cores > 0 {
		cpu.Cores = &cores
	}
	return cpu, ticks
}

// parseTicks reads user, nice, system, idle, iowait, irq, softirq and steal.
// The guest columns that follow are already counted in user and nice.
func parseTicks(fields []string) *cpuTicks {
	if len(fields) < 8 {
		return nil
	}
	var ticks cpuTicks
	for i, text := range fields[:8] {
		value := parseUint(text)
		if value == nil {
			return nil
		}
		ticks.total += *value
		if i == 3 || i == 4 {
			ticks.idle += *value
		}
	}
	return &ticks
}

func usedBetween(before, after *cpuTicks) *float64 {
	if before == nil || after == nil || after.total <= before.total {
		return nil
	}
	// The kernel may lower iowait slightly, so idle can appear to go backwards.
	idle := float64(after.idle) - float64(before.idle)
	return ratio(1 - idle/float64(after.total-before.total))
}

func (c *Collector) readMemory() Memory {
	text, _ := c.readFile("proc/meminfo")
	values := map[string]*uint64{}
	for line := range strings.Lines(text) {
		name, rest, _ := strings.Cut(line, ":")
		if kilobytes := parseUint(field(strings.Fields(rest), 0)); kilobytes != nil {
			bytes := *kilobytes * 1024
			values[name] = &bytes
		}
	}

	memory := Memory{
		TotalBytes:     values["MemTotal"],
		AvailableBytes: values["MemAvailable"],
		SwapTotalBytes: values["SwapTotal"],
	}
	if total, available := memory.TotalBytes, memory.AvailableBytes; total != nil && available != nil && *total > 0 {
		memory.UsedRatio = ratio(1 - float64(*available)/float64(*total))
	}
	if total, free := memory.SwapTotalBytes, values["SwapFree"]; total != nil && free != nil && *free <= *total {
		used := *total - *free
		memory.SwapUsedBytes = &used
	}
	return memory
}

func (c *Collector) readLoad() Load {
	text, _ := c.readFile("proc/loadavg")
	fields := strings.Fields(text)
	return Load{
		Avg1:  parseFloat(field(fields, 0)),
		Avg5:  parseFloat(field(fields, 1)),
		Avg15: parseFloat(field(fields, 2)),
	}
}

func (c *Collector) readNetwork() []Interface {
	text, ok := c.readFile("proc/net/dev")
	if !ok {
		return nil
	}
	rows := []Interface{}
	for line := range strings.Lines(text) {
		// Interface names may contain a colon. The numbers after them do not.
		colon := strings.LastIndex(line, ":")
		if colon < 0 {
			continue // heading
		}
		name := strings.TrimSpace(line[:colon])
		if name == "lo" {
			continue
		}
		fields := strings.Fields(line[colon+1:])
		rows = append(rows, Interface{
			Name:               name,
			ReceiveBytesTotal:  parseUint(field(fields, 0)),
			TransmitBytesTotal: parseUint(field(fields, 8)),
		})
	}
	return rows
}

func (c *Collector) readIO() []Device {
	text, ok := c.readFile("proc/diskstats")
	if _, err := os.Stat(filepath.Join(c.root, "sys/block")); !ok || err != nil {
		return nil
	}
	rows := []Device{}
	for line := range strings.Lines(text) {
		fields := strings.Fields(line)
		name := field(fields, 2)
		if name == "" || discDrives[fields[0]] || !c.isWholeDisk(name) {
			continue
		}
		rows = append(rows, Device{
			Name:            name,
			ReadBytesTotal:  sectorsToBytes(field(fields, 5)),
			WriteBytesTotal: sectorsToBytes(field(fields, 9)),
		})
	}
	return rows
}

// isWholeDisk leaves out partitions, which are not in /sys/block, and virtual
// devices such as loop, RAID and LVM, whose traffic is already counted on the
// disks below them.
func (c *Collector) isWholeDisk(name string) bool {
	target, err := os.Readlink(filepath.Join(c.root, "sys/block", strings.ReplaceAll(name, "/", "!")))
	return err == nil && !strings.Contains(target, "/virtual/block/")
}

func sectorsToBytes(text string) *uint64 {
	sectors := parseUint(text)
	if sectors == nil {
		return nil
	}
	bytes := *sectors * sectorBytes
	return &bytes
}

// rate returns nil when a value is missing or went backwards, for example
// because the interface was created again.
func rate(before, after *uint64, seconds float64) *float64 {
	if before == nil || after == nil || *after < *before || seconds <= 0 {
		return nil
	}
	perSecond := math.Round(float64(*after-*before) / seconds)
	return &perSecond
}

// ratio keeps the value between 0 and 1, with four decimals.
func ratio(value float64) *float64 {
	value = math.Round(min(max(value, 0), 1)*1e4) / 1e4
	return &value
}

func field(fields []string, index int) string {
	if index >= len(fields) {
		return ""
	}
	return fields[index]
}

func parseUint(text string) *uint64 {
	value, err := strconv.ParseUint(text, 10, 64)
	if err != nil {
		return nil
	}
	return &value
}

func parseFloat(text string) *float64 {
	value, err := strconv.ParseFloat(text, 64)
	if err != nil || math.IsNaN(value) || math.IsInf(value, 0) || value < 0 {
		return nil
	}
	return &value
}
