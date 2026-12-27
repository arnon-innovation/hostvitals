// Turns an info and a snapshot response into Prometheus text format 0.0.4.

const diskLabels = ({ mount, device, filesystem }) => ({ mount, device, filesystem });
const networkLabels = ({ interface: name }) => ({ interface: name });
const ioLabels = ({ device }) => ({ device });

const each = (rows, labels, field) => (rows ?? []).map((row) => [labels(row), row[field]]);

export function toPrometheus(info, { cpu, memory, load, disks, network, io }) {
  const infoLabels = {
    hostname: info.hostname,
    os: info.os,
    kernel: info.kernel,
    architecture: info.architecture,
    agent_version: info.agentVersion,
  };

  return [
    metric("info", "gauge", "Server and agent details.", [[infoLabels, 1]]),
    metric("uptime_seconds", "gauge", "Time since the server started.", [[{}, info.uptimeSeconds]]),
    metric("cpu_used_ratio", "gauge", "CPU in use across all cores, from 0 to 1.", [[{}, cpu.usedRatio]]),
    metric("cpu_cores", "gauge", "Number of CPU cores.", [[{}, cpu.cores]]),
    metric("memory_size_bytes", "gauge", "Total memory.", [[{}, memory.totalBytes]]),
    metric("memory_available_bytes", "gauge", "Memory available to programs.", [[{}, memory.availableBytes]]),
    metric("memory_used_ratio", "gauge", "Memory in use, from 0 to 1.", [[{}, memory.usedRatio]]),
    metric("swap_size_bytes", "gauge", "Total swap.", [[{}, memory.swapTotalBytes]]),
    metric("swap_used_bytes", "gauge", "Swap in use.", [[{}, memory.swapUsedBytes]]),
    metric("load1", "gauge", "Load average over 1 minute.", [[{}, load.avg1]]),
    metric("load5", "gauge", "Load average over 5 minutes.", [[{}, load.avg5]]),
    metric("load15", "gauge", "Load average over 15 minutes.", [[{}, load.avg15]]),
    metric("disk_size_bytes", "gauge", "Filesystem size.", each(disks, diskLabels, "totalBytes")),
    metric("disk_used_bytes", "gauge", "Filesystem space in use.", each(disks, diskLabels, "usedBytes")),
    metric("disk_available_bytes", "gauge", "Filesystem space available to programs.", each(disks, diskLabels, "availableBytes")),
    metric("disk_used_ratio", "gauge", "Filesystem space in use, from 0 to 1.", each(disks, diskLabels, "usedRatio")),
    metric("network_receive_bytes_total", "counter", "Bytes received since the server started.", each(network, networkLabels, "receiveBytesTotal")),
    metric("network_transmit_bytes_total", "counter", "Bytes sent since the server started.", each(network, networkLabels, "transmitBytesTotal")),
    metric("io_read_bytes_total", "counter", "Bytes read from the disk since the server started.", each(io, ioLabels, "readBytesTotal")),
    metric("io_write_bytes_total", "counter", "Bytes written to the disk since the server started.", each(io, ioLabels, "writeBytesTotal")),
  ].join("");
}

function metric(name, type, help, samples) {
  const lines = samples
    .filter(([, value]) => value !== null)
    .map(([labels, value]) => `hostvitals_${name}${formatLabels(labels)} ${value}\n`);
  if (lines.length === 0) return "";
  return `# HELP hostvitals_${name} ${help}\n# TYPE hostvitals_${name} ${type}\n${lines.join("")}`;
}

function formatLabels(labels) {
  const pairs = Object.entries(labels)
    .filter(([, value]) => value !== null)
    .map(([name, value]) => `${name}="${escapeLabel(value)}"`);
  return pairs.length ? `{${pairs.join(",")}}` : "";
}

function escapeLabel(value) {
  return value.replaceAll("\\", "\\\\").replaceAll('"', '\\"').replaceAll("\n", "\\n");
}
