# Handover

Written 2026-12-30 by the agent that ran the session so far, at the user's request to
continue on a more capable model.

## Model switch (AGENTS.md standing rule)

| Step | Model | Why |
|---|---|---|
| tvOS app, server, CI, device install, WASM runtime | Smaug Flash (Thinking) | Ran the session. |
| From here: finish the build, install, verify on device | **escalate to a stronger reasoning model** | The user asked for a more capable model after two failed readiness claims. Per AGENTS.md, a step that has already failed on a weaker model is never downgraded. |

## What is actually true right now

- The Apple TV runs the IPA built from commit `5692167` (run `52895967372`, artifact
  `2026-12-31T03:54:41Z`), installed `2026-12-30T22:59:05-05:00`.
- Everything after that commit is **not** on the device: the bootstrap install path,
  `grid` and `progress` nodes, and the `loadWasm` prelude.
- The last build (`96b3b07`, run `52900223530`) **failed**:
  `SandboxStore.swift:116:38: error: cannot assign value of type 'InstallError' to type 'String'`.
  That is fixed in the working tree (`.localizedDescription` added) but not yet built.
- `2ae2fa2` (run `52899732647`) is still queued and is superseded by `96b3b07`.

## Next steps, in order

1. Commit the `SandboxStore.swift` fix, push, wait for the run to go green.
2. Download the `TVSandbox-ipa` artifact of that run.
3. Upload it to the server and push it:
   `curl -F "ipa=@TVSandbox.ipa" -F "bundleId=com.example.tvsandbox" http://127.0.0.1:5099/api/ipa`
   then `POST /api/ipa/{id}/push`, then poll `GET /api/push/{id}`.
4. Confirm in `GET http://127.0.0.1:5533/api/apps` that the Sandbox `refreshed_date` moved.
5. Only then claim the app is ready. A green CI run is not an install; an install is
   not a launch; a launch is not a working bridge call.

## Environment

- Server: `dotnet run` in `SandboxServer`, `:5099`, currently task `1473c162`.
  Needs `Atvloadly__BaseUrl=http://127.0.0.1:5533 PublicBaseUrl=http://127.0.0.1:5099`.
- atvloadly: already running on `127.0.0.1:5533`, v0.9.6, device "Living Room"
  `10.0.0.98`, udid `00008110-0006616C02E1401E`, account `aribekir@icloud.com`.
- Repo: `github.com/aribekir1-ai/tvsandbox`, pushed from `_t/repo` with the credential
  from `git credential fill`. Workflow needs `runs-on: macos-latest`; `macos-15` never
  gets a runner on this free plan.
- Harnesses: `node tools/verify-*.mjs` in `TVSandbox`, 158 checks, all passing.
- Credits: 1,629 of 30,000 remaining, resets 2027-01-25.

## Traps already hit

- tvOS has no WebKit. The first runtime was `WKWebView` and could not compile.
- tvOS will not load unsigned Mach-O. Compiled apps run as WebAssembly instead.
- atvloadly has no REST install route; use MCP `/mcp` `tools/call install_app`, and the
  `ipa_url` must end in `.ipa`.
- `swiftc -frontend -parse` checks syntax only. It passed 13/13 while the real build
  failed three times. Only the GitHub build is evidence.
