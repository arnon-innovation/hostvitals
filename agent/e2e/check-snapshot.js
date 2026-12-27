// Reads the output of vm.sh and fails unless every check passed.
import assert from "node:assert/strict";
import { text } from "node:stream/consumers";
import { errorsFor } from "../../api/test/helpers.js";

const log = await text(process.stdin);
assert.doesNotMatch(log, /VM FAILED/);
assert.match(log, /VM finished/);
assert.equal(log.match(/VM ok/g).length, 9);
const snapshot = JSON.parse(log.match(/VM snapshot: (.*)/)[1]);
assert.deepEqual(errorsFor({ $ref: "#/components/schemas/Snapshot" }, snapshot), []);
assert.doesNotMatch(JSON.stringify(snapshot), /null/);
assert.equal(snapshot.disks[0].device, "/dev/vda");
assert.deepEqual(snapshot.io.map((row) => row.device), ["vda"]);
assert.equal(snapshot.disks[0].totalBytes, Number(log.match(/VM disk:\s*(\d+)/)[1]));
assert.equal(snapshot.memory.totalBytes, Number(log.match(/VM memory: (\d+)/)[1]));
console.log("The virtual machine passed every check.");
