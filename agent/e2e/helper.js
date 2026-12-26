// Runs in its own container next to the agent. See e2e.test.js.
import { createServer, request } from "node:http";
import { connect } from "node:net";

const [, , command, ...args] = process.argv;

const commands = {
  // Sends 20 MB to whoever asks with GET, and accepts anything sent with POST.
  traffic() {
    createServer((req, res) => {
      if (req.method === "GET") return res.end(Buffer.alloc(20_000_000));
      req.resume().on("end", () => res.end());
    }).listen(8080);
  },

  // Holds 1,000 unfinished requests open, then drops them, asking for a real answer both times.
  async flood(token) {
    const sockets = await Promise.all(
      Array.from({ length: 1000 }, () => new Promise((resolve, reject) => {
        const socket = connect(9443, "127.0.0.1", () => {
          socket.write("GET /v1/snapshot HTTP/1.1\r\nHost: x\r\n");
          resolve(socket);
        });
        socket.once("error", reject);
      })),
    );
    for (const socket of sockets) socket.on("error", () => {});
    const whileHeld = await time(token);
    for (const socket of sockets) socket.resetAndDestroy();
    const afterDrop = await time(token);
    console.log(JSON.stringify({ whileHeld, afterDrop }));
  },
};

function time(token) {
  const began = performance.now();
  return new Promise((resolve, reject) => {
    request("http://127.0.0.1:9443/v1/snapshot", { agent: false, headers: { Authorization: `Bearer ${token}` } }, (res) => {
      res.resume().on("end", () =>
        res.statusCode === 200 ? resolve(Math.round(performance.now() - began)) : reject(new Error(res.statusCode)));
    }).on("error", reject).end();
  });
}

await commands[command](...args);
