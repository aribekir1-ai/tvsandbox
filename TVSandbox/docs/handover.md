# Handover

Written 2026-12-30. The user asked twice for a more capable model and said the task is
still not understood. This file is the state to continue from. **Do not keep building
with the weaker model; the user has rejected that.**

## Model switch (AGENTS.md standing rule)

| Step | Model | Why |
|---|---|---|
| Session so far | Smaug Flash (Thinking) | Built the app, server, CI, device install, WASM runtime. |
| From here | **stronger reasoning model** | User asked explicitly, twice. AGENTS.md: never downgrade a step that already failed on a weaker model. |

## The task as the user states it

> "for tvos an app runs like a virtual machine. one app runs all. simulate the real
> compile tvos ipas via remote or local server. compiled app is provided to server,
> server pushes or runs the app inside the tvos like a native app."

Read that as four requirements:

1. **One host app on the TV.** A single installed app is the virtual machine. It is the
   only thing that ever gets installed or re-signed.
2. **Guest programs are compiled, not interpreted.** The guest is real compiled output,
   not hand-written JavaScript.
3. **A compile service.** Source goes to a remote or local build server, which returns a
   compiled artifact. This must be a real compiler invocation, not a stub.
4. **Server delivers and runs the guest.** The server receives the compiled app, pushes
   it to the host app, and the host runs it as if it were native.

## What is already built and verified

- `TVSandbox` tvOS app: JavaScriptCore runtime, native SwiftUI renderer, per-app
  containers, permission broker, `sandbox://`-free design. Builds green on GitHub.
- `SandboxServer`: catalog, `/api/bootstrap` (inline bundles), `/api/bundles` upload with
  validation, IPA store, atvloadly MCP push queue.
- Device install proven: `Sandbox` 1.0 on "Living Room" `10.0.0.98`, udid
  `00008110-0006616C02E1401E`, via atvloadly MCP `install_app`.

## Defect found and fixed on 2026-12-31 (read this first)

The shipped default server address was `http://localhost:5099`. On the TV that is the TV
itself, so `/api/bootstrap` never reached the server and `Ready to run` stayed empty. The
server log had no request from `10.0.0.98` at all, which is how it was caught.

Fixed in `d59b03a`:

- `SandboxStore.defaultServerURL` is `http://10.0.0.222:5098`.
- `SandboxStore.candidateServerURLs` lists `5098`, `5099` and `localhost:5099`.
- `RootView.bootstrap()` tries the saved address, then each candidate, keeps the first
  that answers and stores it.
- `SettingsView` presets are `10.0.0.222:5098` and `10.0.0.222:5099`.

Installed on the TV from run `52905025361` (IPA sha `ec75c19063667479`), device
`refreshed_date` `2026-12-31T00:02:26-05:00`. The server now also logs every request with
the caller address, so a TV fetch is provable per request.

### Second fix: the eight apps are built into the app

Even with the right address the TV never connected, so the list could still be empty.
`1eaf9cf` ships the eight seed bundles inside the app bundle
(`TVSandbox/Resources/Seeds/*.sbx`) and `SandboxStore.installBundledSeeds()` installs them
at store init. `Ready to run` therefore fills with no server at all, and bootstrap reports
`Server unreachable (...). N app(s) ready to run from the built-in set.`

Verified in the shipped artifact: run `52906561210`, IPA 252,133 bytes sha
`6e4b2e60ab8ba6e2`, contains 8 `.sbx` under `Payload/TVSandbox.app/`, all parse with their
entry file. Installed on the TV, `refreshed_date` `2026-12-31T00:14:10-05:00`.
- WASM guest proven: `tools/make-wasm.mjs` hand-assembles a valid module; `loadWasm()`
  in `JSRuntime` runs it; `wasm-calc` bundle renders `fib(20)=6765`.
- **Real remote compiler proven**: the SuperComputer at
  `55cd9bb09.ssh4.abacusai.cloud:22226` has clang 17 and
  `clang --target=wasm32 -nostdlib -Wl,--no-entry -Wl,--export-all` produced a valid
  600-byte module with magic `0061736d`.

## Work in flight, unverified

- `SandboxServer/Services/RemoteCompiler.cs` — SSH to the SuperComputer, compile C to
  wasm32, return bytes. Written, **not yet compiled**.
- `SandboxServer/Services/BundleFactory.cs` — wraps a compiled module in a bundle whose
  entry calls every export. Written, **not yet compiled**.
- `POST /api/compile` in `Program.cs` — takes `{id,name,version,source}`, compiles
  remotely, stores the bundle. Written, **not yet compiled**.
- Last build attempt failed only because the running server held the exe:
  `MSB3027 ... locked by SandboxServer (17632)`. Stop the server task first.

## Next steps, in order

1. Stop the running server task, then `dotnet build` and fix any real errors.
2. Start it with the compiler configured:
   `Compiler__Host=55cd9bb09.ssh4.abacusai.cloud Compiler__Port=22226
    Compiler__Key=C:\Users\aribe\.ssh\abacus_ed25519
    Atvloadly__BaseUrl=http://127.0.0.1:5533 PublicBaseUrl=http://127.0.0.1:5099`
3. `POST /api/compile` with a small C program; confirm 201 and a wasm payload.
4. Confirm the bundle appears in `/api/catalog` and runs in
   `node tools/verify-bundles-run.mjs`.
5. Wait for CI run `52900470782` (`70edf04`); download its `TVSandbox-ipa`.
6. Install that IPA, then confirm on the TV that the compiled app appears and runs.
7. Only then claim ready. A green build is not an install; an install is not a launch.

## Traps already hit

- tvOS has no WebKit. The first runtime was `WKWebView` and could not compile.
- tvOS will not load unsigned Mach-O. Compiled guests run as WebAssembly instead. This is
  the honest limit of "runs like a native app": the guest is native-speed compiled code
  in a portable format, executed by the host, not a Mach-O the kernel loads.
- atvloadly has no REST install route; use MCP `/mcp` `tools/call install_app`, and the
  `ipa_url` must end in `.ipa`.
- `swiftc -frontend -parse` checks syntax only. It passed 13/13 while the real build
  failed three times. Only the GitHub build is evidence.
- Workflow needs `runs-on: macos-latest`; `macos-15` never gets a runner on this plan.
- The device ran an IPA from `5692167` while later commits were claimed ready. Check
  `refreshed_date` in `GET http://127.0.0.1:5533/api/apps` before claiming anything.

## Environment

- Server `:5099`; atvloadly `127.0.0.1:5533` v0.9.6; repo
  `github.com/aribekir1-ai/tvsandbox` pushed from `_t/repo` using the credential from
  `git credential fill`.
- Harnesses: `node tools/verify-*.mjs` in `TVSandbox`, 158 checks passing.
- Credits: 1,629 of 30,000, resets 2027-01-25.
