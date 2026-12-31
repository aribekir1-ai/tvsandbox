// Minimal stand-in for atvloadly so the push path can be exercised without a
// real Apple TV. Serves /healthcheck and a JSON-RPC /mcp endpoint and records
// every tools/call it receives.
import { createServer } from "node:http";
import { appendFileSync, writeFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const logPath = join(here, "..", "..", "_t", "atvloadly-stub.log");
const port = Number(process.env.STUB_PORT ?? 5533);

writeFileSync(logPath, "");

const server = createServer((req, res) => {
  if (req.method === "GET" && req.url === "/healthcheck") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ status: "ok" }));
    return;
  }

  if (req.method === "POST" && req.url === "/mcp") {
    let body = "";
    req.on("data", (chunk) => { body += chunk; });
    req.on("end", () => {
      let parsed = {};
      try { parsed = JSON.parse(body); } catch { /* keep empty */ }
      appendFileSync(logPath, JSON.stringify({ at: new Date().toISOString(), method: parsed.method, params: parsed.params }) + "\n");

      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({
        jsonrpc: "2.0",
        id: parsed.id ?? 1,
        result: {
          content: [{ type: "text", text: "stub accepted install" }],
          isError: false
        }
      }));
    });
    return;
  }

  res.writeHead(404, { "content-type": "application/json" });
  res.end(JSON.stringify({ error: "not found" }));
});

server.listen(port, "127.0.0.1", () => {
  console.log(`atvloadly stub listening on http://127.0.0.1:${port}`);
});
