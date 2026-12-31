# Test report

Run 2026-12-30 on Windows 10.0.26300, .NET SDK 10.0.402, Node v26.13.0, and the
SuperComputer at `55cd9bb09.ssh4.abacusai.cloud:22226` (Swift 6.2, 2 vCPU, 7 GB RAM).

Every line below is something a tool returned in this session. A check that could not
be run is listed as not run.

## Passed

| # | Check | Command | Result |
|---|---|---|---|
| 1 | Manifest rules | `node tools/verify-manifest.mjs` | 29 passed, 0 failed |
| 2 | Bundle rules | `node tools/verify-bundle.mjs` | 15 passed, 0 failed |
| 3 | Catalog rules | `node tools/verify-catalog.mjs` | 10 passed, 0 failed |
| 4 | Project structure | `node tools/verify-pbxproj.mjs` | 26 passed, 0 failed |
| 5 | Server compiles | `dotnet build` | Build succeeded, 0 warnings, 0 errors |
| 6 | Server liveness | `GET /healthz` | `{"status":"ok"}` |
| 7 | Catalog serves both seed apps | `GET /api/catalog` | 2 apps, clock-face 1.2.0 (1356 B), hello-sandbox 1.0.0 (1728 B) |
| 8 | Bundle download matches catalog checksum | `GET /api/apps/hello-sandbox/1.0.0/bundle.sbx` | 1728 bytes, sha256 `0733971f8e93…` equal to the catalog value |
| 9 | IPA upload stores and hashes | `POST /api/ipa` | id `d8ac6219ff33`, 35 bytes, sha256 `4184054d5fed…` |
| 10 | Push queue reaches the device API | `POST /api/ipa` with `push=1` | status `installed`, 1 attempt |
| 11 | Push actually called atvloadly | stub log | `tools/call` `install_app` with `ipaPath` of the stored file |
| 12 | Unknown IPA push rejected | `POST /api/ipa/deadbeef/push` | 404 |
| 13 | Unknown bundle rejected | `GET /api/apps/nope/9.9.9/bundle.sbx` | 404 |
| 14 | Non-IPA upload rejected | `POST /api/ipa` with a `.sbx` | 400 |
| 15 | Unreachable atvloadly retries then fails | stub down on 5533 | `pushing` → `retrying` ×2 → `failed` at attempt 3 |
| 16 | Swift syntax | `swiftc -frontend -parse` on the SuperComputer | 13 files parsed, 0 failures |
| 17 | Seed bundles execute | `node tools/verify-bundles-run.mjs` | 18 passed, 0 failed — both bundles evaluate, define `render`/`handle`, return a renderable tree, and every button id handles without throwing |
| 18 | Server serves the JS bundles after reseeding | `GET /api/catalog` and both bundle URLs | clock-face 1.2.0 (1781 B, sha `1c1ab9c83557…`), hello-sandbox 1.0.0 (1190 B, sha `fb25d08fb625…`), entry `main.js` present in both, downloaded sha equal to the catalog value |

Check 15 is the failure path: with nothing listening on the configured port the queue
retried three times with backoff and marked the job failed rather than hanging.

## Build history

| Run | Result | Detail |
|---|---|---|
| 52893037285 | failure | `Harnesses` passed; `Build for tvOS` failed at `BridgeRouter.swift:2:8: error: no such module 'WebKit'`. tvOS ships no WebKit, so the original `WKWebView` runtime could not exist on the platform. |
| 52893282246 | cancelled | `Harnesses` passed. `Build for tvOS` ran 15m01s and was cancelled with zero steps recorded and no log blob (`BlobNotFound`), so the macOS runner never started the job. |
| 52893349834 | cancelled | Same shape: `Harnesses` passed including the new bundle-execution step, `Build for tvOS` cancelled after 16m45s with no steps and no logs. |
| 620e9a6 | failure | Runner assigned and the build actually compiled. One error: `SandboxBridge.swift:54:16: error: call to main actor-isolated instance method 'isGranted(_:for:)' in a synchronous nonisolated context`, plus a `JSValue(nullIn:)` coercion warning. |
| 9e063c5 | see below | `granted` now uses `MainActor.assumeIsolated` and null arguments go through a non-optional helper. |

The account is on the GitHub **free** plan with no self-hosted runners
(`/actions/runners` returns `total_count: 0`). The repository is public, so macOS
minutes should be free. With `runs-on: macos-15` two runs were cancelled after ~15
minutes with no steps and no log blob (`BlobNotFound`); with `runs-on: macos-latest` a
runner was assigned within a minute and the compile ran. The label was the cause.

The WebKit failure is the reason the runtime is JavaScriptCore. It was a real
platform constraint, not a configuration mistake, and the first design could not have
worked on an Apple TV.

## Not run

| Check | Why |
|---|---|
| Install `TVSandbox.ipa` on an Apple TV with atvloadly | No Apple TV is reachable from this machine. `arp -a` lists 10.0.0.1, .5, .98, .169 and AirPlay ports 7000 and 49152 are closed on every one. atvloadly also needs a paired device and an Apple ID, neither of which exists here. |
| Run TVStream on the Apple TV | Same blocker: no device. The TVStream IPA from the earlier handover is unsigned and cannot be installed without atvloadly and a device. |
| Sandbox bridge on a device | Needs the app running on tvOS. The simulator job in CI covers launch, not bridge calls. |
| atvloadly against the real service | atvloadly is not installed here and Docker is not available on this machine. The push client was exercised against `tools/atvloadly-stub.mjs`, which speaks the same `/healthcheck` and `/mcp` JSON-RPC shapes. The real tool's argument names are unverified. |

## How to close the gaps

```bash
# on a Linux host with avahi and Docker
docker run --security-opt seccomp:unconfined -d --name=atvloadly --restart=always \
  -p 5533:80 -v /srv/atvloadly:/data \
  -v /var/run/dbus:/var/run/dbus \
  -v /var/run/avahi-daemon:/var/run/avahi-daemon \
  ghcr.io/bitxeno/atvloadly:latest

# server pointed at it
cd SandboxServer
Atvloadly__BaseUrl=http://<host>:5533 dotnet run --urls http://0.0.0.0:5099

# push the sandbox itself
curl -F "ipa=@TVSandbox.ipa" -F "bundleId=com.example.tvsandbox" -F "push=1" \
  http://<host>:5099/api/ipa

# then TVStream
curl -F "ipa=@TVStream.ipa" -F "bundleId=com.example.tvstream" -F "push=1" \
  http://<host>:5099/api/ipa
```

Pair the Apple TV first under `Settings → Remotes and Devices → Remote App and Devices`.
