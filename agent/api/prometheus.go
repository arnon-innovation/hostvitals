package api

import (
	"bytes"
	"fmt"
	"strconv"
	"strings"

	"hostvitals/agent/collect"
)

// sample is one line. A nil value is left out.
type sample struct {
	labels string
	value  any
}

// prometheus writes text format 0.0.4.
func prometheus(info collect.Info, s collect.Snapshot) []byte {
	var out bytes.Buffer
	write := func(name, kind, help string, samples ...sample) {
		started := false
		for _, sample := range samples {
			value, ok := format(sample.value)
			if !ok {
				continue
			}
			if !started {
				fmt.Fprintf(&out, "# HELP hostvitals_%s %s\n# TYPE hostvitals_%s %s\n", name, help, name, kind)
				started = true
			}
			fmt.Fprintf(&out, "hostvitals_%s%s %s\n", name, sample.labels, value)
		}
	}
	gauge := func(name, help string, value any) { write(name, "gauge", help, sample{value: value}) }

	one := uint64(1)
	write("info", "gauge", "Server and agent details.", sample{labels(
		"hostname", info.Hostname, "os", info.OS, "kernel", info.Kernel,
		"architecture", &info.Architecture, "agent_version", &info.AgentVersion), &one})
	gauge("uptime_seconds", "Time since the server started.", info.UptimeSeconds)
	gauge("cpu_used_ratio", "CPU in use across all cores, from 0 to 1.", s.CPU.UsedRatio)
	gauge("cpu_cores", "Number of CPU cores.", s.CPU.Cores)
	gauge("memory_size_bytes", "Total memory.", s.Memory.TotalBytes)
	gauge("memory_available_bytes", "Memory available to programs.", s.Memory.AvailableBytes)
	gauge("memory_used_ratio", "Memory in use, from 0 to 1.", s.Memory.UsedRatio)
	gauge("swap_size_bytes", "Total swap.", s.Memory.SwapTotalBytes)
	gauge("swap_used_bytes", "Swap in use.", s.Memory.SwapUsedBytes)
	gauge("load1", "Load average over 1 minute.", s.Load.Avg1)
	gauge("load5", "Load average over 5 minutes.", s.Load.Avg5)
	gauge("load15", "Load average over 15 minutes.", s.Load.Avg15)

	disk := func(d collect.Disk) string {
		return labels("mount", &d.Mount, "device", &d.Device, "filesystem", &d.Filesystem)
	}
	network := func(n collect.Interface) string { return labels("interface", &n.Name) }
	device := func(d collect.Device) string { return labels("device", &d.Name) }

	write("disk_size_bytes", "gauge", "Filesystem size.",
		each(s.Disks, disk, func(d collect.Disk) any { return d.TotalBytes })...)
	write("disk_used_bytes", "gauge", "Filesystem space in use.",
		each(s.Disks, disk, func(d collect.Disk) any { return d.UsedBytes })...)
	write("disk_available_bytes", "gauge", "Filesystem space available to programs.",
		each(s.Disks, disk, func(d collect.Disk) any { return d.AvailableBytes })...)
	write("disk_used_ratio", "gauge", "Filesystem space in use, from 0 to 1.",
		each(s.Disks, disk, func(d collect.Disk) any { return d.UsedRatio })...)
	write("network_receive_bytes_total", "counter", "Bytes received since the server started.",
		each(s.Network, network, func(n collect.Interface) any { return n.ReceiveBytesTotal })...)
	write("network_transmit_bytes_total", "counter", "Bytes sent since the server started.",
		each(s.Network, network, func(n collect.Interface) any { return n.TransmitBytesTotal })...)
	write("io_read_bytes_total", "counter", "Bytes read from the disk since the server started.",
		each(s.IO, device, func(d collect.Device) any { return d.ReadBytesTotal })...)
	write("io_write_bytes_total", "counter", "Bytes written to the disk since the server started.",
		each(s.IO, device, func(d collect.Device) any { return d.WriteBytesTotal })...)
	return out.Bytes()
}

func each[Row any](rows []Row, labels func(Row) string, value func(Row) any) []sample {
	samples := make([]sample, len(rows))
	for i, row := range rows {
		samples[i] = sample{labels(row), value(row)}
	}
	return samples
}

func format(value any) (string, bool) {
	switch value := value.(type) {
	case *uint64:
		if value != nil {
			return strconv.FormatUint(*value, 10), true
		}
	case *float64:
		if value != nil {
			return strconv.FormatFloat(*value, 'f', -1, 64), true
		}
	}
	return "", false
}

var escaper = strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", `\n`)

// labels takes names (string) and values (*string) in turn.
func labels(pairs ...any) string {
	var parts []string
	for i := 0; i < len(pairs); i += 2 {
		if value := pairs[i+1].(*string); value != nil {
			parts = append(parts, fmt.Sprintf(`%s="%s"`, pairs[i], escaper.Replace(strings.ToValidUTF8(*value, "\uFFFD"))))
		}
	}
	return "{" + strings.Join(parts, ",") + "}"
}
