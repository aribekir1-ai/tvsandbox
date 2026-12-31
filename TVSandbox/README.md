# TVSandbox

A sandbox runtime for Apple TV. One app is installed on the Apple TV; every other
app is delivered to it as a bundle and runs inside that container. Native `.ipa`
files are pushed to the device separately through atvloadly.

```
TVSandbox/          tvOS app, SwiftUI + WebKit
SandboxServer/      ASP.NET Core app server, catalog, IPA store, push queue
TVSandbox/tools/    Node harnesses and an atvloadly stub
.github/workflows/  tvOS build, IPA packaging, simulator launch
```

## What the sandbox can and cannot do

tvOS enforces code signing at the kernel boundary. A container app cannot load and
execute another app's Mach-O binary, and there is no JIT and no `dlopen` of unsigned
code. A "sandbox that runs other IPAs natively" is therefore not buildable on tvOS by
any means, signed or not. tvOS also ships no WebKit, so a web view is not an option
either: the runtime is JavaScriptCore plus a native renderer.

What this app does instead:

| Capability | How |
|---|---|
| Run third-party apps without installing them | App bundles are JavaScript packages executed in JavaScriptCore and drawn with native SwiftUI controls |
| Give apps host capabilities | A `sandbox` object exposed to JavaScript routes to native code, gated by per-app permissions the user grants |
| Isolate apps from each other | Separate container directory, separate storage file, separate JS context per app |
| Hand off to real native apps | `canOpenURL` plus `LSApplicationQueriesSchemes` deep links |
| Install native IPAs | Not in the app: the server pushes them to atvloadly, which installs them on the device |

## Install

Only `TVSandbox.ipa` goes on the Apple TV. Everything else is served.

```bash
# 1. server
cd SandboxServer
dotnet run --urls http://0.0.0.0:5099

# 2. atvloadly (Linux host with avahi, or any host atvloadly supports)
docker run --security-opt seccomp:unconfined -d --name=atvloadly --restart=always \
  -p 5533:80 -v /path/to/mount/dir:/data \
  -v /var/run/dbus:/var/run/dbus \
  -v /var/run/avahi-daemon:/var/run/avahi-daemon \
  ghcr.io/bitxeno/atvloadly:latest

# 3. point the server at it
Atvloadly__BaseUrl=http://<atvloadly-host>:5533 dotnet run --urls http://0.0.0.0:5099
```

On the Apple TV: `Settings → Remotes and Devices → Remote App and Devices`, pair with
the PIN shown in the atvloadly web UI, then install `TVSandbox.ipa`.

In the app, set the server address under Settings, then Refresh.

## Server API

| Method | Path | Purpose |
|---|---|---|
| GET | `/healthz` | liveness |
| GET | `/api/catalog` | apps with bundle URL, sha256 and size |
| GET | `/api/bootstrap` | the same apps with every bundle inlined as base64, so a launch installs in one request |
| GET | `/api/apps/{id}/{version}/bundle.sbx` | the bundle itself |
| POST | `/api/bundles` | upload a bundle as multipart `bundle` or a raw JSON body; validated before it is stored |
| POST | `/api/compile` | compile C to wasm on the remote host and store the resulting bundle |
| DELETE | `/api/bundles/{id}/{version}` | remove a bundle from the catalog |
| GET | `/api/ipa` | stored IPAs and their status |
| GET | `/api/ipa/{id}/download.ipa` | the IPA itself, for atvloadly to fetch |
| POST | `/api/ipa` | multipart `ipa`, optional `bundleId`, `push=1` |
| POST | `/api/ipa/{id}/push` | enqueue an install |
| GET | `/api/push` | queue snapshot |
| GET | `/api/push/{id}` | one job: queued, pushing, retrying, installed, failed |

Push jobs run one at a time with three attempts and a linear backoff, because
atvloadly pairs a single device at a time.

## Bundle format

A bundle is one JSON file. No zip, so there is no archive parser to get wrong.

```json
{
  "manifest": {
    "id": "hello-sandbox",
    "name": "Hello Sandbox",
    "version": "1.0.0",
    "entry": "main.js",
    "permissions": ["storage"],
    "minRuntime": 1,
    "summary": "optional"
  },
  "files": [
    { "path": "main.js", "encoding": "utf8", "data": "function render(){…}" }
  ]
}
```

Rules enforced before anything is written to disk: id `[a-z0-9][a-z0-9-]{2,47}`,
three-part numeric version, entry is a relative `.js` path present in `files`,
no duplicate permissions, `minRuntime` at most the runtime's API version, every path
relative with no `..`, no backslash, no drive letter, no empty segment, at most 512
files, 8 MB per file, 32 MB per bundle.

An app defines two functions:

```js
function render() { return { type: "vstack", children: [ … ] }; }
function handle(id) { /* a button with that id was pressed */ }
```

Node types: `vstack`, `hstack`, `text`, `button`, `spacer`, `image`, `scroll`, `box`,
`grid` (`columns` 1-8) and `progress` (`value` 0-1, optional `width`).
Each takes optional `text`, `id`, `size`, `spacing`, `weight`, `color` (`#rrggbb`),
`width`, `height` and `children`.

## Bundled test apps

| App | What it exercises |
|---|---|
| `hello-sandbox` | storage round trip through the bridge |
| `clock-face` | persisted theme, network permission probe |
| `media-player` | `progress` node, transport buttons, media permission |
| `photo-grid` | `grid` node with twelve tiles and a selection |
| `quiz-show` | state across questions, score persisted to storage |
| `weather-dash` | `box` cards, `image` nodes, network refresh |
| `wasm-calc` | a compiled WebAssembly module (`assets/calc.wasm`) instantiated with `loadWasm()` and called from the app |

## Compiled apps

tvOS will not load an unsigned Mach-O binary: the kernel enforces code signing, there
is no JIT, and `dlopen` of unsigned code is refused. A sandbox cannot change that.

What it can run is compiled code in a portable format. A bundle may carry `.wasm`
files; the runtime hands each one to JavaScriptCore as a byte array and defines:

```js
var calc = loadWasm("assets/calc.wasm");
calc.add(2, 3);   // 5
calc.fib(20);     // 6765
```

The module is compiled ahead of time (C, C++, Rust or Zig targeting `wasm32`), shipped
unsigned, and executed by the WebAssembly engine inside the sandbox. `tools/make-wasm.mjs`
builds the sample module byte by byte and checks `add` and `fib` before writing it, so
the pipeline is testable without a toolchain on the build machine.

On launch the app calls `/api/bootstrap` once, installs every bundle it does not
already have at that version, and lists them under **Ready to run**.

## Bridge

```js
sandbox.storageSet("key", "value");
sandbox.storageGet("key");
sandbox.hasPermission("network");
sandbox.netFetch("https://example.com/data.json", function (body, error) { … });
sandbox.exit();
```

`storage*` needs the `storage` permission, `netFetch` needs `network` and accepts only
http and https, `media` and `notify` are declared but not yet wired to a native
surface. A call without its grant returns an empty value or `false` rather than
throwing. Grants are per app id and survive updates.

## Verify

```bash
cd TVSandbox
node tools/verify-manifest.mjs    # 29 checks
node tools/verify-bundle.mjs      # 15 checks
node tools/verify-catalog.mjs     # 10 checks
node tools/verify-pbxproj.mjs     # 26 checks
```

The harnesses mirror the Swift rules; they do not execute Swift. The real compile is
the `Build TVSandbox` workflow, which builds for `appletvos`, packages
`Payload/TVSandbox.app` into `TVSandbox.ipa`, and launches the app in the tvOS
simulator.

## Limits

- Free Apple IDs allow about three active sideloaded apps and the app expires after
  seven days unless atvloadly re-signs it.
- atvloadly's web UI has no authentication. Keep it on a trusted LAN.
- The sandbox runs JavaScript bundles drawn with native controls. It does not run
  native binaries, and tvOS has no WebKit, so HTML apps are not supported.
