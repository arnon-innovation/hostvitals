// Compiled, never run. Each line under @ts-expect-error must be a mistake, or the build fails.

import { type Group, HostvitalsClient, type Snapshot } from "hostvitals-sdk";

const server = new HostvitalsClient({ url: "https://web-1.example.com:9443", token: process.env.HOSTVITALS_TOKEN });

const all: Snapshot = await server.snapshot();
const cores: number | null = all.cpu.cores;

// @ts-expect-error CPU use may be null
all.cpu.usedRatio.toFixed(2);
// @ts-expect-error the list may be null
all.disks.length;
// @ts-expect-error a value in the list may be null
all.disks?.[0]?.usedRatio.toFixed(2);
// @ts-expect-error the host name may be null
(await server.info()).hostname.length;

if (all.cpu.usedRatio !== null) all.cpu.usedRatio.toFixed(2);
const mounts: string[] = all.disks?.map((disk) => disk.mount) ?? [];

const some = await server.snapshot({ include: ["cpu", "load"], signal: AbortSignal.timeout(1_000) });
some.load.avg1;
// @ts-expect-error memory was not asked for
some.memory;
// @ts-expect-error there is no such group
await server.snapshot({ include: ["gpu"] });

for await (const { io } of server.watch({ include: ["io"], onError: (error) => error.message })) io?.length;
for await (const reading of server.watch({ intervalMs: 10_000 })) reading.network?.[0]?.interface;

const groups: Group[] = ["cpu", "memory", "load", "disks", "network", "io"];
// @ts-expect-error certificate checks cannot be turned off
new HostvitalsClient({ url: "https://x", token: "x", rejectUnauthorized: false });

export { cores, groups, mounts };
