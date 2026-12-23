# DSH Companion

**Bring DeepSeek Harness to a HarmonyOS NEXT phone.** A lightweight host bridge runs on the desktop and a native ArkTS / ArkUI client runs on the phone. After pairing you can follow tasks, receive permission requests and decide them from the phone, continue conversations, save presented artifacts, and receive local notifications for task completion or low account balance.

Current version: App **1.15.1** / bridge **1.15.0** (bridge protocol `v1`).

> Privacy: this repository contains only generic source and deployment templates. It does not contain real server addresses, owned domain names, router/LAN identifiers, administrative keys, device tokens, or real conversation screenshots. Hostnames in examples are placeholders; numeric loopback and reserved test addresses remain only where the software's local transport or tests require them.

## Features

- **Task overview**: current/history tasks, status filters, phase, todo progress, run summary.
- **Phone-first approvals**: allow once or reject a DSH tool permission request; unanswered requests return to the existing desktop flow.
- **Live progress**: elapsed time and short user-facing labels for the current tool activity. Reasoning text, raw command arguments and tool results are not sent.
- **Conversation**: real user prompts and non-empty assistant text only, with paging for older messages; supports text and controlled image attachments.
- **Artifacts and files**: explicitly presented results and recorded workspace changes; authenticated downloads without exposing absolute host paths.
- **Local notifications**: completion/failure/attention and approval requests; tapping forces a fresh snapshot and opens the latest entry.
- **Low-balance alert**: periodic check of the real wallet balance, configurable threshold, severity cooldown, and withdrawal after recovery or disabling. Only balance/threshold/state/time are stored.
- **Session metrics strip**: DSH-compatible turns/steps, decode `tok/s`, cumulative tokens, cache-hit rate and context occupancy.
- **1.15.1 large-download fix on the phone**: the bridge cap was gone, but the app still used HarmonyOS buffered `request()`, whose single-response limit is 5MB/50MB depending on API level. A 56.2MB APK therefore failed immediately. 1.15.1 uses `requestInStream`: chunks go straight to private cache, then the system save picker opens, and the cached file is copied in 1MiB blocks to the chosen destination with byte-count verification and cache cleanup. The file is never held in memory and does not hit the buffered response cap. The saved emulator file measured 58,919,683 bytes.
- **1.15.0 file transfers have no fixed total-size cap**: deliverable/changed-file downloads no longer use one whole-file read with DSH’s 32MB default cap. The bridge reads DSH ranges (starting at 1MiB and shrinking the transport range if DSH reports a per-range cap) until EOF. Phone download read timeout is 0 while connection timeout remains; exact bytes written are still checked. Token auth, path verification, regular-file checks, host-path hiding and no arbitrary file access remain. Prompt/image limits are provider/protocol constraints separate from file downloads.
- **1.14.1 bridge hotfix (no phone reinstall needed)**: DSH persists a model choice as a `model/selection` event while the last `request/header` still describes the previous actual request. Reading only the header made a chosen model appear to revert. The bridge now prefers the latest selection, so the next snapshot/poll immediately reflects the chosen model name, revision badge and effort. The model menu prefers the selected provider and removes duplicates. Permission/Craft write APIs are unchanged. The real phone task now reads back the selected `DeepSeek-V4.1-Flash High` and `Deep mode`.
- **1.14.0 interactive runtime status strip**: every control can now be changed from the phone. Tap Permission to choose a preset; tap Bridge on/off to toggle the Craft MCP bridge; tap Clean/Deep mode to switch and wait for the plugin to drain; tap the model or revision badge to choose a model and an Off/Low/High/Max effort. Device-authenticated requests reach DSH `permissionPresets`, `sessionController.selectModel` and the Craft plugin’s own local authenticated API, then audit and refresh. Failures show a reason and leave state unchanged.
- **1.13.0 runtime status strip**: above the metrics, matching the desktop composer toolbar — effective permission preset, Craft plugin MCP bridge on/off and clean/deep mode, model revision badge (for example 1214), display name and reasoning effort (for example DeepSeek-V4.1-Flash High). Read-only aggregation from session state and the optional plugin’s local state files; no plugin-management action is performed.
- **Voice and images**: speech-to-text fills the composer for editing; images are selected through the system picker.

## Repository layout

```text
harmony/                         HarmonyOS NEXT app (ArkTS / ArkUI)
  entry/src/main/ets/
    pages/                       ArkUI view, lifecycle and orchestration
    services/                    API, SSE, credentials, notifications, voice
    domain/                      Pure task/result rules (no I/O)
    utils/                       Pure formatting (zero imports)
    model/                       DTOs, view models, normalizers
bridge/                          DeepSeek Harness host plugin (Node.js ESM)
  src/
    bridge.js                    Application cases, snapshots and approvals
    dsh-tasks.js                 DSH host adapter
    domain/                      Pure event → view projection
    http-server.js               HTTP / SSE transport
    store.js                     Persistence
    protocol.js                  Protocol, redaction, one-time pairing
  tests/                         Behavior tests
  bin/                           Local admin CLI
tools/check-architecture.mjs     Executable dependency guard
docs/ARCHITECTURE.md             Layers, dependency rules and roadmap
releases/                        Unsigned release HAP
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the dependency graph, layer constraints and future work.

## Desktop bridge

### Requirements

- DeepSeek Harness desktop with plugin support
- Node.js 22 or later
- Your own trusted HTTPS endpoint for access outside the machine; the bridge defaults to a local loopback listener

### Inspect status

```powershell
cd bridge
.\bin\dsh-mobile-admin.cmd status
```

A healthy bridge reports `version: 1.15.0`, protocol `1`, service `dsh-mobile-bridge`.

### Configuration

The plugin entry is `bridge/cordis.patch.yml`. Start from the loopback-only default and change it only when your deployment requires it. Important options:

- `listenHost` / `listenPort`: local bind address and port.
- `publicBaseUrl`: the HTTPS base URL you configure in the phone. The repository has no real value; `https://YOUR_PUBLIC_HOST:39421` is only a format placeholder.
- `trustProxyHeaders`: enable only behind a controlled reverse proxy that sets a trustworthy original-protocol header. Never expose plaintext non-loopback traffic directly.
- `basePath`: optional proxy prefix; must match the proxy.
- `approvalFallbackMs`: time to wait before returning an unanswered approval to desktop.
- `maxSessions`, `maxHistoryTurns`: bounds for tasks and per-task todo history.

### Public-access template (no real address)

1. Put the bridge behind a trusted HTTPS reverse proxy. The proxy-to-app leg may be a controlled private-network or local connection.
2. Keep SSE unbuffered: disable proxy buffering/compression and allow a long read timeout.
3. If the proxy is on another host, bind the bridge to the needed private interface and restrict its firewall source.
4. Set `publicBaseUrl` to your own HTTPS endpoint and never expose the admin surface publicly.
5. Enter that same HTTPS endpoint in the phone, followed by a one-time pairing code from the desktop.

Do **not** use a router administration address as the app server address. Do not expose the admin port, management CLI, SSH or default bridge port to the whole Internet. Admin endpoints accept only local loopback origins and must remain unavailable publicly.

### Security boundaries

- Device bearer tokens protect mobile API access; non-loopback requests require HTTPS by default unless an explicit unsafe-LAN debug mode is selected.
- Pairing codes are short-lived, single-use and normalized. Devices can be revoked individually.
- The phone sees task titles, session state, displayable dialogue, a controlled file list and bounded attachment reads; it cannot request arbitrary host paths.
- Tool summaries are redacted and bounded. Raw reasoning, full command arguments and tool results are never returned.
- State, devices, audit data and tokens are local private data and are ignored by Git. Build outputs and caches are also ignored.

## Mobile app

- Native HarmonyOS NEXT ArkTS / ArkUI project under `harmony/`.
- Open it in DevEco Studio, configure your own signing, then build debug or release.
- The phone must use an HTTPS bridge endpoint that you operate and can reach.
- `releases/` contains an unsigned release HAP for artifact verification or your own signing; it is not a distributable signed package.

Pairing flow: confirm bridge health, generate a one-time code on desktop, enter your HTTPS endpoint and code on the phone, then allow notification access to receive background completion/approval notifications. Microphone and system image-picker permissions are requested only for the corresponding features.

## Tests and architecture guard

```powershell
cd bridge
npm test
npm run check:architecture
```

- **Bridge behavior tests**: 39 passing; protocol, approval queue, balance alerts, session/todo projection, conversation/progress/metrics, file/download boundaries, HTTP auth and SSE.
- **Architecture guard**: enforces inward static imports, infrastructure-free domain code and acyclic local dependencies. Current result: 23 source modules, 30 local edges, zero violations and zero cycles.
- Harmony builds require DevEco Studio / hvigor and its SDK; they are outside the Node bridge test suite.

## Version and artifact

- Version: **1.15.0**
- HarmonyOS `versionCode`: **1120100**
- Bridge protocol: **v1**
- Release HAP: `releases/DSH-Suixing-1.15.1-harmony-release-unsigned.hap`
- Size: **540,469 bytes**
- SHA-256: `bd3ea11eaa40f5a01b9b656feb5369a3cbe60ef6d253097a9973bf35173cee1c`

Before publishing this sanitized snapshot we removed real network addresses, owned domains, host/router identifiers, historical deployment logs and screenshots. Git history was rewritten so earlier commits are no longer part of the repository.

## License

Private project; no open-source license is granted.
