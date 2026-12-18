# Current revision

Plugin **1.19**, bundled with **si-notch 0.4.49**, retries session events separately from usage reports. A rejected or slow usage write no longer blocks completion or presence. The observer retries queued outcomes before usage and retains the original event ID and time. Existing settings and queues are preserved.

[Runtime source at `dfea85e846a543aa40d4699edbee7c685b45d468`](https://github.com/eugeneb1ack/si-notch/tree/dfea85e846a543aa40d4699edbee7c685b45d468/plugins/hermes)

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref dfea85e846a543aa40d4699edbee7c685b45d468 --no-enable
```

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `6cec3081deb71d5c6607db41a35e4b9b38e57c96f366a345963442a035e6c52c` |
| `plugin.yaml` | `e69bdf3fc65b71e1090b1fdc93a29a99f080b833e5ed4bb0fb9b2afea2c26ff7` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `acfab38546654040b3563517cf44e29ca881fb7d3ea279a6e3193cf82f12762b` |
| `schedule_catalog.py` | `a3542d08948d88c166e17eceb09f7693ba23e958ca8145b496db88f7b0a2fd4f` |

# Previous plugin 1.18

Plugin **1.18** adds the standalone read-only `schedule_catalog.py` metadata exporter used in the Crons tab. The observer hooks and existing plugin settings are unchanged. The app sends its bundled reader on demand over an already connected SSH account; upgraded remote hooks or a gateway restart are not required to view existing schedules. Native installations include the same reader as a standalone helper. See [Crons](../../docs/crons.md).

# Previous plugin 1.17

Plugin **1.17**, bundled with app **0.4.39**, recovers missing terminal hooks for API requests as well as managed workers. API activity is bound to one started admission in the same profile, including its sequence, generation, owner epoch and observed turn. The observer reads the committed native outcome without scanning transcripts or changing native state. Completed, failed, interrupted and unknown outcomes retain their distinct meanings. A newer admission or observed turn prevents an older result from changing current work; settled and superseded snapshots stop replaying Working.

Automated regressions cover API failure without a worker row, successful and interrupted outcomes, unknown resolution, observer restart, disconnected delivery, reservation mismatches, ambiguous reservations, source isolation and newer turns. On 2026-11-05, all eight enabled profiles on one remote macOS host loaded 1.17 through the gateway reload protocol. Installed hashes matched this revision, profile configuration bytes were preserved and all production queues were empty. A controlled admission in an isolated SQLite fixture on that host used the installed trainer observer and real SSH relay: installed Mac app 0.4.38 showed Working, then Error after the admission failed without a final hook. The live cache, journal and outbox emptied. No model request or native production data mutation was used in this check; a new real provider-failure run and separate Web UI hot activation were not verified.

Immutable runtime source: [`030de2450e5cc173da64c96f1cdf2ff1d8da833b`](https://github.com/eugeneb1ack/si-notch/tree/030de2450e5cc173da64c96f1cdf2ff1d8da833b/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 030de2450e5cc173da64c96f1cdf2ff1d8da833b --no-enable
```

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `ecb6ce8c3941c267fecb75a498a0004934e008c96a26610e973cdb79d243c6c8` |
| `plugin.yaml` | `3dd8790d1556c0ad92c1e5b9eae716f5200dde42eba8a354836b13239b40e2af` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `acfab38546654040b3563517cf44e29ca881fb7d3ea279a6e3193cf82f12762b` |

# Previous plugin 1.16

Plugin **1.16**, bundled with app **0.4.38**, restores active sessions after a telemetry reconnect or Mac app restart. The live observer keeps a bounded in-memory snapshot of each current task and retries it before historical queues, preserving the original event ID and timestamp. Hook outcomes and reconciled native outcomes both remove their matching turn from that cache; a heartbeat never invents new task progress. Snapshots are not persisted and cannot survive the owning process. Text sharing is rechecked before retry.

The Mac app acknowledges orphaned completion receipts without creating empty session cards, repairs an existing History entry when available, and retains the actual completion time for known tasks. Remote setup refreshes both the gateway and a compatible running API/dashboard sidecar. Automated coverage includes reconnect replay, late outcomes, cleared cards, history repair, privacy changes, bounded caches and profile-scoped activation. On 2026-11-04, installed app 0.4.38 and the observer in eight remote profiles were checked on macOS. A real API run remained Working through a target-scoped SSH interruption (reconnected in 2.43 seconds); restarting the Mac app restored the same active session and original event time in 1.79 seconds, before another tool event. The visible card then reached Done with its actual final response. Both commands and the native completed run were verified. The API listener shares the reloaded gateway process on this host; the separate Web UI did not confirm hot activation and is not covered by that live claim. Long physical network outages, host crashes and other runtime entry points remain unverified.

Immutable runtime source: [`1e20bcf46aaec8f1292f189cdbce6f9b641139a3`](https://github.com/eugeneb1ack/si-notch/tree/1e20bcf46aaec8f1292f189cdbce6f9b641139a3/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 1e20bcf46aaec8f1292f189cdbce6f9b641139a3 --no-enable
```

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `687e00c1c27fd4e48b523a0d2aab2db0b42f6ef6eb107e7afa72611496922832` |
| `plugin.yaml` | `14fead58d1010f6f199874a22819cd1b12a09fa49587f3fb46759dda07ff173b` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `acfab38546654040b3563517cf44e29ca881fb7d3ea279a6e3193cf82f12762b` |

# Previous plugin 1.15

Plugin **1.15**, bundled with app **0.4.34**, recovers a managed worker’s missing final hook from the committed native execution ledger. The existing heartbeat reads only its own profile database. A private `active-executions` journal records opaque admission/execution and turn identities before activity is delivered; no prompts, tool content or native database writes are involved. Successful, failed, interrupted and unknown outcomes remain distinct. A confirmed interrupted worker closes without success; an unknown execution remains waiting. Generation, owner epoch and latest-turn checks prevent another execution’s outcome from changing the current task. Unsupported schemas retain hook-only behavior.

Immutable runtime source: [`52b6de6fba263745db245f4672e859ca24bc2754`](https://github.com/eugeneb1ack/si-notch/tree/52b6de6fba263745db245f4672e859ca24bc2754/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 52b6de6fba263745db245f4672e859ca24bc2754 --no-enable
```

On 2026-10-24, a real remote API task completed during a forced interruption of the app-owned telemetry tunnel. The native completed outcome was observed in the private outbox before reconnection; automatic recovery delivered Done and restored idle, with empty queues. A separate native Kanban worker restart reproduced a missing final hook in plugin 1.14: native execution was interrupted while its old card remained Working after the replacement completed. With plugin 1.15 installed in the same profile, a repeated native reclaim automatically closed the interrupted execution and restored idle without replaying a success or restarting the Mac app. These checks used target-scoped operator restarts.

A subsequent real scratch task on the same day received SIGKILL only at its verified managed-worker PID while a safe terminal call was in flight. The gateway's PID and birth remained unchanged. Installed app 0.4.34 (build 61) moved Working → Waiting, then closed the interrupted execution and restored idle. Native evidence retained a crashed task run and a terminal/interrupted admission; no completed outcome was reported. Both delivery queues and the execution journal were empty. The disposable task was archived with its crash record retained. This establishes one actual managed-worker SIGKILL path; host crashes and other runtime entry points remain unverified.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `f63503ecc5a9b961e439c6b424b60424a815d76d6365afc9766edc64110b2e16` |
| `plugin.yaml` | `66f6b4fd55efc594b892960698082fed8eda5245de86fb4cf46c73dcc6fc9f32` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `acfab38546654040b3563517cf44e29ca881fb7d3ea279a6e3193cf82f12762b` |

# Previous plugin 1.14

Plugin **1.14**, bundled with app **0.4.33**, persists outcome receipts until delivery is acknowledged, retries them through the existing heartbeat and avoids process-local sequence counters. Auxiliary/compression requests do not start task activity. Tool-only fallback IDs are accepted only after session/LLM lifecycle established their identity. The event format and registered hooks remain compatible.

Immutable runtime source: [`50d5fd9bbe872d770830cddb96584700411490b0`](https://github.com/eugeneb1ack/si-notch/tree/50d5fd9bbe872d770830cddb96584700411490b0/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 50d5fd9bbe872d770830cddb96584700411490b0 --no-enable
```

The private lifecycle outbox contains opaque routing and outcome metadata, never task text or tool output. Updates preserve settings and pending queues; explicit clone identity changes are refused while either outbox is nonempty. Automated regressions cover rejected ACKs, identical replay, worker restarts, auxiliary activity, missing outcomes and same-turn terminal fencing. Historical packets that were never recorded cannot be reconstructed as successful outcomes.

On 2026-10-24, one real API task on the remote `backend-coder` profile was checked with installed app 0.4.33 (build 60) and plugin 1.14. One terminal call waited 20 seconds and returned the expected marker with exit code 0. The native run and session admission both completed; their session identity matched the app's opaque session ID. Working, Done with the final reply, and Online / No active tasks were visually verified in the production app. Read-only status samples retained idle with zero active tasks for more than two minutes and four fresh presence receipts after completion, without reopening the completed turn. Installed runtime hashes matched this revision and both delivery queues were empty. No profile settings or existing tasks were changed. This check covers one successful API task; live delivery failure, worker restart, interruption and other entry points remain outside its scope.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `303d3faea61b0ee8b98395ec9e78d8cd1d1687f5aadf5c34051ed37c8a2bcc98` |
| `plugin.yaml` | `8c54fca1dda68407d72605a44232a296fe57b73f560e96205f9f8495a1d5a884` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `2a24af2e874e9ff35fdb77d318e1b6806e9274658ca99ef9c63b4c034760ae60` |

# Previous plugin 1.13

Plugin **1.13**, bundled with app **0.4.31**, uses the native Mac helper for delivery checks when available and adds an explicit `setup --new-instance` operation for a deliberately cloned profile. A clone identity change is refused while its usage queue is nonempty. Ordinary setup and updates preserve the existing identity, text preference, helper/socket settings, unknown fields and pending usage queue. The lifecycle observer and its event format are unchanged from 1.12.

Immutable runtime source: [`0cc545064c5ff3dbd39f635d3fd9b1b46d51a3bd`](https://github.com/eugeneb1ack/si-notch/tree/0cc545064c5ff3dbd39f635d3fd9b1b46d51a3bd/plugins/hermes). The native installer requires this full commit SHA, not a tag or branch.

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 0cc545064c5ff3dbd39f635d3fd9b1b46d51a3bd --no-enable
```

Automated checks cover 100 local profiles plus two SSH groups of 100 profiles, 900 task records, 100 concurrent IPC deliveries, separate heartbeat expiry, duplicate/out-of-order events, connector removal, local profile discovery, stable setup and upgrade preservation. These controlled fixtures do not represent 300 running model processes. Existing 1.12 observers remain compatible; the Mac update does not require rewriting their settings or changing remote socket paths.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `2094332e3b2b4c67434947296d86cbb95d1fc3aa522571c84d57aa90a86ca241` |
| `plugin.yaml` | `e6cd326df9e94b028c01672fdadab19596576f481f96b66bbf6ff6567198a734` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `09bbe844a56d9085bd44d1aba4240f60f22f8634c78a82111cca47320d0d2fbc` |

# Previous plugin 1.12 verification

Plugin **1.12**, bundled with app **0.4.29**, corrects unsuccessful turn status, bounds the complete relay exchange by one deadline, preserves a buffered acknowledgement after a peer closes, and refuses stale-socket recovery when the holder check is incomplete.

Immutable runtime source: [`70fa311597d68a4f19de23e4c26eb39af7e6af46`](https://github.com/eugeneb1ack/si-notch/tree/70fa311597d68a4f19de23e4c26eb39af7e6af46/plugins/hermes). The native installer requires a full commit SHA, not a tag.

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 70fa311597d68a4f19de23e4c26eb39af7e6af46 --no-enable
```

Lifecycle, configuration preservation, deadlines and socket acknowledgement cases have isolated regression tests.

On 2026-10-23, app-managed setup updated eight already-enabled remote profiles and the shared relay from plugin 1.10 to 1.12. All 17 installed file hashes match the release sources; all 17 backups and the setup receipt were verified. Profile configurations and plugin settings remained byte-for-byte unchanged. The running gateway's `plugins.list` reported version 1.12, 15 hooks, enabled and no load error for every profile. All eight resumed presence in installed app 0.4.29. Plugin handlers were reloaded without restarting the gateway. No new model turn was submitted in this deployment check, so it does not add live turn or token-accounting coverage for 1.12.

A subsequent real API task on the same day completed two terminal calls with the expected markers and exit code 0. The installed app was observed showing Working, then Done, the final reply and a History row with a checkmark. Four unique model requests belonged to one completed task, without incomplete-data status. The saved usage matched the native per-model ledger: 74,232 input tokens (including 52,736 cached), 221 output tokens, 74,453 total. This includes 619 tokens for title generation in addition to the main run's 73,834. The task total was visible as 74.45K in both its card and History. Native automation disconnected while opening the separate Usage window, so its detailed screen was not visually verified. This check covers one real API turn in one profile, not every entry point or model.

Update the installed plugin separately; an app update does not replace a running remote plugin. The observer does not submit answers or approve tools.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `2094332e3b2b4c67434947296d86cbb95d1fc3aa522571c84d57aa90a86ca241` |
| `plugin.yaml` | `282b89089ffede7175c53389b0bb1f8d2de7a3ceca41979125cdde46f83cbe01` |
| `relay.py` | `b387d9f5b6d22bd3a76cf51f4b44a845c3bb67d5b2e13cf2866123f173a24728` |
| `configure.py` | `b003dd06592b7949887ac584fb39a9dd9ea8a60c059432a05ccbb0ccd484cc18` |

# Previous plugin 1.11 verification

Plugin **1.11**, bundled with app **0.4.27**, adds an opaque identity to human-input notifications. The app can distinguish a new question from an ordinary waiting status and show instructions for responding in the original chat or terminal. The observer does not approve actions or submit answers.

Immutable runtime source: [`38e50861b6601aaf0c5acffa839c38c2be525a3e`](https://github.com/eugeneb1ack/si-notch/tree/38e50861b6601aaf0c5acffa839c38c2be525a3e/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 38e50861b6601aaf0c5acffa839c38c2be525a3e --no-enable
```

Lifecycle/privacy fixtures and the local application suite passed. Remote deployment and a live human-input roundtrip for this plugin revision have not been verified. Existing profile configuration and approval policies are unchanged; update the plugin separately through the existing installation flow.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `0ed6b838535a3b396ef1a60ed93f3c8676e6800daec156448007349f4bdfd883` |
| `plugin.yaml` | `95a543cbb7fa2fe353930a5461bea42fd1f6e21bb5ecae734a7481e01a809b40` |
| `relay.py` | `81a5abb7088c6c1ff9ca9b25f6cb4aa4e71ef19206b20092ae2dac994fb90d91` |
| `configure.py` | `eed5b0c81a73a8aefa33c2e7fb226539b6d98ac0ffeeb9db971e6bc273ce06f8` |

# Previous plugin 1.10 verification

Plugin **1.10** adds task attribution and a bounded private numeric outbox. Requests retain stable identity and the parent turn captured before a child call. The application acknowledges usage only after saving its journal; retries do not increase totals.

On 2026-10-22, app-managed setup updated all eight already-enabled remote profiles and the shared relay (17 files, zero profile configuration changes). All 17 backups and the setup receipt were verified; installed SHA-256 values match the bundled sources. Live `plugins.list` reports version 1.10, 15 hooks, enabled and no load error in every profile. All eight resumed presence in the installed application. No gateway restart was required. A subsequent real API task and one native child produced five requests whose token fields match the native per-model ledger, including title generation (89,816 tokens). Replaying each request three times through the remote relay left all counts unchanged. The queue/retry behavior, parent-turn isolation and durable acknowledgement were tested locally, including a real helper and Unix socket.

App release: **0.4.26**. Immutable runtime source: [`856b403c633c248ae14b0e80abd9339f637996cb`](https://github.com/eugeneb1ack/si-notch/tree/856b403c633c248ae14b0e80abd9339f637996cb/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 856b403c633c248ae14b0e80abd9339f637996cb --no-enable
```

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `8b932802293303b10488afc6a2248751fcceb23476483290916f6de1cc5ca9d6` |
| `plugin.yaml` | `2faa06d7b674f3a69c11fc9e0115b98c06e7b1d13de2df77d8e19b3ab05ef99d` |
| `relay.py` | `81a5abb7088c6c1ff9ca9b25f6cb4aa4e71ef19206b20092ae2dac994fb90d91` |
| `configure.py` | `eed5b0c81a73a8aefa33c2e7fb226539b6d98ac0ffeeb9db971e6bc273ce06f8` |

## Previous plugin 1.8 verification

Plugin version: **1.8**. App release: **0.4.15**.

Immutable runtime source: [`29ccd66be43adad63abff82a2112d5cc083fbed4`](https://github.com/eugeneb1ack/si-notch/commit/29ccd66be43adad63abff82a2112d5cc083fbed4).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref 29ccd66be43adad63abff82a2112d5cc083fbed4 --no-enable
```

The application bundles these runtime files. Plugin 1.8 adds profile heartbeats every 30 seconds, bound to Hermes native plugin unload. App-managed setup deploys it without changing profile identity, text sharing or configuration. Adapter lifecycle/privacy tests, the full app suite and a real Lane API task passed. Live presence recovered after restarting si-notch, remained separate from active work, and was delivered from all eight enabled profiles.

A finite live check observed fresh receipts from every enabled profile for more than three minutes. Interrupting only the application-owned SSH child changed transport to retrying and profile/task display to Last seen/unknown; it reconnected automatically in 2.65 seconds and a new Lane heartbeat arrived 15.73 seconds after interruption. The test API run returned SI_NOTCH_AGENT_OK, with the installed Agents view showing Lane working and then idle while still online. No gateway restart or profile configuration changes were required.

## Previous plugin 1.7 verification

Plugin version: **1.7**. App release: **0.4.11**.

Immutable runtime source: [`abb6ae74296be712cdba2d25ec7d623137746e5c`](https://github.com/eugeneb1ack/si-notch/tree/abb6ae74296be712cdba2d25ec7d623137746e5c/plugins/hermes).

```sh
hermes plugins install eugeneb1ack/si-notch/plugins/hermes --ref abb6ae74296be712cdba2d25ec7d623137746e5c --no-enable
```

This published revision bundles the runtime files listed below. On the tested remote macOS host, the previous 1.2-second plugin process deadline failed five of seven presence delivery probes with the running gateway's PATH. Plugin 1.7 runs the app-managed Python relay with Hermes' current interpreter and allows 2.5 seconds for startup and bounded delivery. The same seven probes all succeeded in 0.82–1.02 seconds after the fix. Disconnection still fails open with a five-second retry backoff.

The app setup protocol updated only the observer source and manifest in eight already-enabled profiles. The remote receipt verified that unrelated configuration remained unchanged. Some reload acknowledgements exceeded the native timeout; a subsequent read of the running gateway's `plugins.list` confirmed version 1.7, 13 hooks and no load error in every selected profile. Profile discovery and identity handling also have regression cases for a single default profile and three profiles with arbitrary names.

| File | SHA-256 |
| --- | --- |
| `__init__.py` | `3986d2bfce069e041cbae033639799c1cb57478e53b6ae338dba8424fe097cd6` |
| `plugin.yaml` | `04600584c52f108d5958b008ae7866ccbd407fa37f873b7de1ba463a5f16527e` |
| `relay.py` | `96939a4aca0e194207fdbd9fc6a24e99c9a0222fbd1a223a5cfc71958da5e3f2` |
| `configure.py` | `eed5b0c81a73a8aefa33c2e7fb226539b6d98ac0ffeeb9db971e6bc273ce06f8` |

Real API sessions on Hermes 0.22.2 were checked in the installed application: the parent displayed `gpt-6.1-sol` and `medium`, two task titles and progress, its actual session project and tool history. Its native child displayed `gpt-6-luna` and `medium`; the persisted terminal result had exit code 0 and the requested marker, and the child returned 323. A live run exposed premature child termination when the parent finished a turn; reducer regression coverage now preserves background activity until the child's own completion, with explicit session termination, stale expiry and retention checks.

All six Display detail switches have native bitmap checks, alongside reducer, helper/socket and adapter regression coverage. Request bodies, reasoning text, child goals/summaries and unrelated tool content are excluded. Task titles follow the profile text-sharing preference.

The native Hermes installer handler was previously verified with the same package layout in an empty temporary profile, including update-in-place and settings preservation. The full CLI bootstrap in a fresh data root timed out while preparing its Python environment; that limitation is not an installation success claim.

Other Hermes versions, platforms and entry points require their own live verification. Actual metadata is shown only when supplied by the runtime.
