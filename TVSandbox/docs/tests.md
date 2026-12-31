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
| 19 | tvOS build, IPA packaging and simulator launch | GitHub Actions run `52895967372` | `Harnesses`, `Build for tvOS` and `Launch in simulator` all `success`; `TVSandbox.ipa` 224,212 bytes uploaded as an artifact |
| 20 | App renders in the tvOS simulator | screenshot artifact `TVSandbox-screenshot` | The Sandbox home screen drew with the title, the server address, Refresh / Native Apps / Settings buttons and the Installed and Catalog sections |
| 21 | Real atvloadly MCP handshake | `POST /mcp` initialize, notifications/initialized, tools/list | Session id issued, 7 tools listed: `get_account_list`, `get_app_list`, `get_device_list`, `get_install_status`, `get_refresh_status`, `install_app`, `refresh_app` |
| 22 | Sandbox installed on the real Apple TV | `POST /api/ipa/{id}/push` against atvloadly v0.9.6 | `installed` in 1 attempt; atvloadly reports `Sandbox` 1.0, udid `00008110-0006616C02E1401E`, expires `2027-01-06T22:59:04-05:00`, `refreshed_result: true` |
| 23 | TVStream refreshed on the real Apple TV | MCP `refresh_app` with `app_id: 3` | `App refresh task queued`, then `TVStream One` 2.0.0 `refreshed_result: true`, refreshed `2026-12-30T22:59:19`, expiry moved from `21:45:30` to `22:59:19` on 2027-01-06 |
| 24 | Paired device discovered | `GET /api/devices` | `Living Room`, `10.0.0.98:49152`, udid `00008110-0006616C02E1401E`, `connection: RPPairing`, `status: paired` |
| 25 | Bundle upload, multipart and raw body | `POST /api/bundles` | 201 both ways, sha256 `a8741f5b285a…`, 334 bytes |
| 26 | Uploaded bundle reaches the catalog and downloads intact | `GET /api/catalog`, `GET /api/apps/upload-test/1.0.0/bundle.sbx` | `upload-test` 1.0.0 listed, download 334 bytes with the same sha256 and entry `main.js` |
| 27 | Invalid bundles rejected at upload | `POST /api/bundles` with bad id, traversal path, missing entry, empty body | 400 each, with the specific reason: `app id "Bad_ID" must be …`, `unsafe path "../escape.js"`, `entry point main.js is missing`, `empty body` |
| 28 | Uploaded bundle runs | `node` VM with a sandbox stub | `render()` returned `{type:'text', text:'uploaded bundle'}` and `handle` is a function |
| 29 | Bundle delete | `DELETE /api/bundles/upload-test/1.0.0` twice | 200 then 404; catalog back to `clock-face` and `hello-sandbox` |
| 30 | Six test apps served | `GET /api/catalog` | `clock-face` 1.2.0, `hello-sandbox` 1.0.0, `media-player` 1.0.0 (1665 B), `photo-grid` 1.0.0 (1203 B), `quiz-show` 1.0.0 (1834 B), `weather-dash` 1.0.0 (1714 B) |
| 31 | Bootstrap inlines every bundle | `GET /api/bootstrap` | 200, 14,937 bytes, 6 apps, each base64 payload decodes to the byte count and sha256 in the catalog |
| 32 | New apps run and render | `node tools/verify-bundles-run.mjs` | 66 passed, 0 failed across all six bundles, including `grid` columns and `progress` values in range |
| 33 | Hand-assembled WASM module is valid and correct | `node tools/make-wasm.mjs` | `WebAssembly.validate` true, 103 bytes, `add(2,3)=5`, `add(-1,1)=0`, `fib(0)=0`, `fib(1)=1`, `fib(10)=55`, `fib(20)=6765` |
| 34 | WASM bundle runs through the same loader the app uses | `node tools/verify-bundles-run.mjs` | 75 passed, 0 failed; `assets/calc.wasm` validates and `wasm-calc` renders and handles `run` |
| 35 | Seven apps served with the module intact | `GET /api/catalog`, `GET /api/bootstrap` | 7 apps; `wasm-calc` bundle 1424 B sha matches, embedded module 103 B with magic `0061736d` |
| 36 | Real C compiled to wasm on the remote host | `POST /api/compile` with `add`, `square`, `fib` | 201, wasm 753 B, bundle 2595 B, sha256 `5d38ec2758c2…` |
| 37 | Compiled exports compute | `node` instantiating the served bundle | magic `0061736d`, `WebAssembly.validate` true, exports `add, square, fib`, `add(6,7)=13`, `square(9)=81`, `fib(20)=6765` |
| 38 | Compiled bundle runs through the sandbox loader | `node tools/verify-bundles-run.mjs` | 83 passed, 0 failed, including `c-compiled` wasm validity, render and handle |
| 39 | GitHub compiles the C app to wasm | run `52901291637`, job `Compile C app to wasm` | success; artifact `compiled-wasm` 789 B, magic `0061736d`, `WebAssembly.validate` true, `add(6,7)=13`, `square(9)=81`, `fib(20)=6765` |
| 40 | GitHub builds and packages the IPA | run `52901291637`, job `Build for tvOS` | success, `TVSandbox.ipa` 241,289 bytes, sha256 `b962cb82619dfa7c…` |
| 41 | That IPA installed on the Apple TV | `tools/install-run.sh 52901291637` | push `installed` in 1 attempt; device `refreshed_date` moved from `22:59:05` to `23:30:08` on udid `00008110-0006616C02E1401E` |
| 42 | Simulator launch | run `52901291637`, job `Launch in simulator` | success |
| 43 | Catalog and bootstrap each serve eight apps | `curl http://10.0.0.222:5099/api/catalog`, `/api/bootstrap` | 8 and 8: `c-compiled, clock-face, hello-sandbox, media-player, photo-grid, quiz-show, wasm-calc, weather-dash` |
| 44 | The TV ever asked the server for that list | server log of task `603109cc` | **failed** — no request from `10.0.0.98` at all; the shipped default was `http://localhost:5099`, which on the TV is the TV itself, so `Ready to run` stayed empty |
| 44a | The TV reaches the server once the address is set | `netstat -an` on the host | **passed** — `10.0.0.222:5099 <- 10.0.0.98:56062 ESTABLISHED`, so the Sandbox app on the Apple TV is connected. This proves the fetch, not that eight rows are drawn on screen |
| 45 | Default address and fallback fixed | `SandboxStore.defaultServerURL`, `RootView.bootstrap` | default is now `http://10.0.0.222:5098` with fallback across `5099` and `localhost:5099`; bootstrap keeps the first candidate that answers. Harnesses 29/33/10/26/83 passed |
| 46 | Fixed build installed on the TV | `tools/install-run.sh 52905025361` | push `installed` in 1 attempt; IPA 242,415 bytes sha `ec75c19063667479`; device `refreshed_date` moved to `2026-12-31T00:02:26-05:00` on udid `00008110-0006616C02E1401E` |
| 47 | Server logs each request with the caller address | `SandboxServer/Program.cs` middleware | build 0 warnings; `catalog` 9 and `bootstrap` 9 served on `5098` and `5099`; log lines read `req 10.0.0.222 GET /api/catalog -> 200` |
| 48 | The eight apps ship inside the app | `TVSandbox/Resources/Seeds/*.sbx`, `SandboxStore.installBundledSeeds()` | 8 seed bundles copied; installed at store init, so `Ready to run` fills with no server. Harnesses 29/33/10/26/83 passed |
| 49 | The shipped IPA really contains them | run `52906561210` artifact, `unzip TVSandbox.ipa` | 8 `.sbx` at `Payload/TVSandbox.app/`, all 8 parse with their `entry` file present: c-compiled 1.0.0, clock-face 1.2.0, hello-sandbox 1.0.0, media-player 1.0.0, photo-grid 1.0.0, quiz-show 1.0.0, wasm-calc 1.0.0, weather-dash 1.0.0 |
| 50 | That IPA installed on the TV | `tools/install-run.sh 52906561210` | push `installed` in 1 attempt; IPA 252,133 bytes sha `6e4b2e60ab8ba6e2`; device `refreshed_date` moved to `2026-12-31T00:14:10-05:00` on udid `00008110-0006616C02E1401E` |

Check 22 and 23 are the device tests that were previously listed as not run. The
install went through the queue, the MCP `install_app` tool and atvloadly's own
`task.StartInstallApps`, and atvloadly's app list is the evidence that the app is on
the device.

Check 15 is the failure path: with nothing listening on the configured port the queue
retried three times with backoff and marked the job failed rather than hanging.

## Build history

| Run | Result | Detail |
|---|---|---|
| 52893037285 | failure | `Harnesses` passed; `Build for tvOS` failed at `BridgeRouter.swift:2:8: error: no such module 'WebKit'`. tvOS ships no WebKit, so the original `WKWebView` runtime could not exist on the platform. |
| 52893282246 | cancelled | `Harnesses` passed. `Build for tvOS` ran 15m01s and was cancelled with zero steps recorded and no log blob (`BlobNotFound`), so the macOS runner never started the job. |
| 52893349834 | cancelled | Same shape: `Harnesses` passed including the new bundle-execution step, `Build for tvOS` cancelled after 16m45s with no steps and no logs. |
| 620e9a6 | failure | Runner assigned and the build actually compiled. One error: `SandboxBridge.swift:54:16: error: call to main actor-isolated instance method 'isGranted(_:for:)' in a synchronous nonisolated context`, plus a `JSValue(nullIn:)` coercion warning. |
| 9e063c5 | failure | Compile reached `SandboxBridge.swift:103,105,107,109: error: call to method 'nullValue' in closure requires explicit use of 'self' to make capture semantics explicit`. |
| 5692167 | see below | Explicit `self.` added inside the escaping `Task` closure. |

The account is on the GitHub **free** plan with no self-hosted runners
(`/actions/runners` returns `total_count: 0`). The repository is public, so macOS
minutes should be free. With `runs-on: macos-15` two runs were cancelled after ~15
minutes with no steps and no log blob (`BlobNotFound`); with `runs-on: macos-latest` a
runner was assigned within a minute and the compile ran. The label was the cause.

The WebKit failure is the reason the runtime is JavaScriptCore. It was a real
platform constraint, not a configuration mistake, and the first design could not have
worked on an Apple TV.

## Build provenance

The IPA installed on the Apple TV was built from commit `5692167` (run `52895967372`,
artifact created `2026-12-31T03:54:41Z`) and installed at `2026-12-30T22:59:05-05:00`.
Everything merged after that commit is **not** on the device:

| Commit | Run | Build | On device |
|---|---|---|---|
| `5692167` | 52895967372 | success, IPA 221,839 B | yes, installed 22:59 |
| `6a2bd47` | 52898108701 | success | no, never downloaded |
| `f5d4da6` | 52898605897 | success | no, never downloaded |
| `2ae2fa2` | 52899732647 | queued | no |
| `96b3b07` | 52900223530 | in progress | no |

So the device binary predates the bootstrap install path, the `grid` and `progress`
nodes and the `loadWasm` prelude. The seven bundles are served by the server and would
appear in the catalog, but the installed app cannot install them on launch and cannot
draw `grid` or `progress`.

## Not run

| Check | Why |
|---|---|
| Sandbox bridge calls on the device | Needs someone at the Apple TV to open Sandbox and press a button. The simulator job covers launch and rendering, not a bridge round trip. |
| atvloadly `install_app` argument names beyond `ipa_url` | `account_id` and `device_id` are optional and were left unset; atvloadly picked the only valid account and the only paired device itself. |

## How the device test was run

```bash
# server, pointed at the local atvloadly and at its own download URL
cd SandboxServer
Atvloadly__BaseUrl=http://127.0.0.1:5533 PublicBaseUrl=http://127.0.0.1:5099 \
  dotnet run --urls http://0.0.0.0:5099

# upload the built IPA, then push it
curl -F "ipa=@TVSandbox.ipa" -F "bundleId=com.example.tvsandbox" \
  http://127.0.0.1:5099/api/ipa
curl -X POST http://127.0.0.1:5099/api/ipa/<id>/push
curl http://127.0.0.1:5099/api/push/<id>
```

atvloadly rejects an `ipa_url` that does not end in `.ipa`, so the download route is
`/api/ipa/{id}/download.ipa`. That rejection was observed and is why the route has
that name.
