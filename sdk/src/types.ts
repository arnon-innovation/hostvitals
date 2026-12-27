// Generated from api/openapi.yaml by "npm run generate". Do not edit.

export type Info = {
  hostname: string | null;
  /** Name and version of the Linux distribution. */
  os: string | null;
  kernel: string | null;
  /** `amd64` or `arm64`. More may be added. */
  architecture: string;
  uptimeSeconds: number | null;
  agentVersion: string;
};

export type Group = "cpu" | "memory" | "load" | "disks" | "network" | "io";

/** Every group is present unless `include` was used. */
export type Snapshot = {
  /** Time of the reading in UTC. */
  collectedAt: string;
  cpu?: Cpu;
  memory?: Memory;
  load?: Load;
  disks?: Disk[] | null;
  network?: NetworkInterface[] | null;
  io?: IoDevice[] | null;
};

export type Cpu = {
  /** Average of all cores. Idle and iowait do not count as use. */
  usedRatio: number | null;
  cores: number | null;
};

export type Memory = {
  totalBytes: number | null;
  availableBytes: number | null;
  /** 1 - availableBytes / totalBytes. */
  usedRatio: number | null;
  swapTotalBytes: number | null;
  swapUsedBytes: number | null;
};

/** Load averages as Linux reports them, not divided by the number of cores. */
export type Load = {
  avg1: number | null;
  avg5: number | null;
  avg15: number | null;
};

/** One real filesystem. Virtual ones such as tmpfs are skipped, and each device is listed once. */
export type Disk = {
  mount: string;
  device: string;
  filesystem: string;
  totalBytes: number | null;
  usedBytes: number | null;
  availableBytes: number | null;
  /** usedBytes / (usedBytes + availableBytes). */
  usedRatio: number | null;
};

/** One network interface. `lo` is skipped. Totals restart when the server restarts. */
export type NetworkInterface = {
  interface: string;
  receiveBytesTotal: number | null;
  transmitBytesTotal: number | null;
  receiveBytesPerSecond: number | null;
  transmitBytesPerSecond: number | null;
};

/** One whole disk. Partitions are skipped. Totals restart when the server restarts. */
export type IoDevice = {
  device: string;
  readBytesTotal: number | null;
  writeBytesTotal: number | null;
  readBytesPerSecond: number | null;
  writeBytesPerSecond: number | null;
};
