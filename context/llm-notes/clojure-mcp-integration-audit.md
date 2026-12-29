# `clojure-mcp` Reproducibility & Integration Audit

Date: 2026-12-29
Scope: Evaluating whether Katak's reproducible configuration (`devenv.nix`, `devenv.yaml`, `devenv.lock`, `deps.edn`, `.envrc`, `.gitignore`, `AGENTS.md`) enables and integrates well with `bhauman/clojure-mcp` (`:repl` profile).
Sources: Direct workspace inspection, live `list_nrepl_ports` check, and adversarial peer review via Codex (`gpt-6.3-astra`) inspecting `bhauman/clojure-mcp` `v0.7.0`, `nrepl/nrepl` `1.8.0`, `tools.deps`, and locked `devenv` modules.

---

## Executive Verdict

**Partially ready.** The `devenv` foundation is strong and cleanly profiled, but project-level integration with `clojure-mcp` is not wired up yet.

### What Already Works Well
- **Pinned toolchain (`devenv.nix` + `devenv.lock`):** Provides JDK 25 (`jdk25` on macOS, `jdk25_headless` on Linux), Clojure CLI `1.12.8.1686` (wrapping `rlwrap`), `clojure-lsp`, `clj-kondo`, `babashka`, `ripgrep`, `jq`, `curl`, and `sqlite3`.
- **Clean profile separation:** Base, `prod`, `build`, `dev` (default in `devenv.yaml`), and `web` isolate server runtime artifacts (`outputs.prod-runtime`, `katak-run`) from local developer and agent tooling.
- **Git hygiene (`.gitignore`):** Already ignores `.nrepl-port`, `.cpcache/`, `.clj-kondo/.cache/`, and `.lsp/.cache/`.

### What Is Missing Today
- **`deps.edn` has no `:aliases`:** No `:dev`, `:test`, `:nrepl`, or `:mcp` aliases. Running `list_nrepl_ports` finds no server and falls back to a hardcoded `clojure -Sdeps '{:deps {nrepl/nrepl {:mvn/version "1.3.0"}}}' ...` suggestion.
- **No `devenv` launchers for nREPL or MCP:** No canonical command guarantees the pinned `devenv` `clojure`/JDK and `$DEVENV_ROOT` working directory.
- **No `.clojure-mcp/config.edn`:** No project-level hint or `cljfmt` guardrail.
- **No Linux `lsof` in `dev` profile:** Breaks `list_nrepl_ports` process scanning on minimal Linux hosts.
- **Empty `AGENTS.md` (0 bytes):** No documented REPL or `devenv` workflow for coding agents.
- **Incomplete `enterTest` coverage:** Only base `java` 25 and `sqlite3` checks exist; `build` and `dev` profiles lack Clojure tool checks.

---

## High-Impact Technical Findings & Traps

### 1. Do NOT put `:start-nrepl-cmd` in `.clojure-mcp/config.edn`
In `bhauman/clojure-mcp` `v0.7.0` (`clojure-mcp.nrepl-launcher`), setting `:start-nrepl-cmd` in project config triggers an early startup path that **launches a fresh nREPL JVM even when `.nrepl-port` already exists**.
- **Consequences:** Overwrites `.nrepl-port`, splits the developer and agent across separate JVMs with divergent state, risks a 30-second startup timeout on cold Maven downloads, and lets an older JVM's `deleteOnExit` delete a newer JVM's `.nrepl-port`.
- **Fix:** Give the project REPL **one explicit owner** (`katak-nrepl`), let `clojure-mcp` attach lazily over loopback via `.nrepl-port` / `list_nrepl_ports`, and use `:start-repl-hint` in `.clojure-mcp/config.edn` instead.

### 2. Isolate `clojure-mcp` via Repo-Pinned `-Srepro -T:mcp`
Running `clojure-mcp` in different CLI modes has materially different reproducibility and classpath isolation:
- `clojure -Tmcp start`: Depends on user-global `~/.clojure/tools/mcp.edn` (not reproducible across machines).
- `clojure -X:mcp`: Merges project dependencies and source paths, risking version conflicts (`clojure-mcp v0.7.0` uses `malli 0.19.1` and `nrepl 1.3.1`, while Katak uses `malli 0.20.4` and targets `nrepl 1.8.0`).
- **`clojure -Srepro -T:mcp :config-profile :repl` (Recommended):** Uses Clojure CLI **tool mode** to isolate MCP's dependency graph from Katak's, pins the exact `clojure-mcp` tag/SHA in `deps.edn`, and suppresses `~/.clojure/deps.edn` via `-Srepro`.

### 3. Host PATH Leakage & Working Directory Outside `direnv`
Observed directly on macOS: outside an activated `devenv` shell, `clojure` resolves to `/opt/local/bin/clojure` (MacPorts) and `java` resolves to `/usr/local/bin/java` rather than Nix's pinned derivations.
- GUI/editor/CLI MCP clients often launch without executing `.envrc`.
- Additionally, `clojure-mcp.main/start` overwrites `:project-dir` with the JVM's current working directory unless `:not-cwd true` is set.
- **Fix:** Provide `katak-nrepl` and `katak-mcp` scripts in `devenv.nix` (`profiles.dev.module`) that explicitly `cd "$DEVENV_ROOT"` and `exec "$DEVENV_PROFILE/bin/clojure" -Srepro ...`. Configure non-`direnv` MCP clients to invoke `devenv --no-tui -P dev shell -- katak-mcp` (and verify zero stray bytes on stdout, since stdout carries MCP JSON-RPC framing).

### 4. `list_nrepl_ports` Depends on `lsof` (No `ss`/`ps` Fallback)
In `clojure-mcp v0.7.0`, `list_nrepl_ports`:
1. Reads `.nrepl-port` from the project directory.
2. Runs `lsof -nP -iTCP -sTCP:LISTEN | grep -Ei 'java|clojure|babashka|bb|nrepl'`.
3. Probes candidate ports over nREPL and evaluates a working-directory check.
- **Linux gap:** Minimal Linux hosts may lack `lsof`; add `lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.lsof ]` to `profiles.dev.module.packages`.
- **macOS note:** System `lsof` lives at `/usr/sbin/lsof`; ensure `/usr/sbin` remains on PATH for GUI MCP clients.
- **Multi-project caution:** Discovery probes other local nREPLs on the machine; agents should confirm the returned project directory matches Katak before evaluating.

### 5. `paren_repair` Uses `parinfer` Java + Whole-File `cljfmt` by Default
- In `clojure-mcp v0.7.0`, `paren_repair` uses `org.clojars.oakes/parinfer` `0.4.0` (`com.oakmac.parinfer.Parinfer/indentMode`) in-process—neither `parinfer-rust` nor `parinferish` is needed, and no live nREPL is required.
- **Side effect:** By default, `paren_repair` also runs `cljfmt` over the entire file (even on already-balanced input), which can introduce noisy diffs. Set `:cljfmt false` in `.clojure-mcp/config.edn` until Katak adopts an explicit formatting policy.
- **Eval caveat:** `clojure_eval` auto-repairs unbalanced delimiters on submitted expressions, so successful evaluation does not prove the source file on disk parses cleanly.

### 6. `clj-mcp.repl-tools` Is Dynamically Injected
`clojure-mcp` evaluates its bundled `repl_helpers.clj` into the target Clojure JVM on lazy port initialization.
- Do **not** add `clj-mcp.repl-tools` as a dependency or require it in `dev/user.clj` or tests.
- Do not assume identical helper support in Babashka or future `shadow-cljs` sessions.

### 7. `deps.edn` Alias Merge Semantics & JDK 25 Flags
- In `tools.deps`, `:jvm-opts` **concatenates without deduplicating**, and `:main-opts` is **last-alias-wins**. Putting `:jvm-opts` in both `:dev` and `:test` duplicates JVM flags whenever composed as `-M:dev:test:nrepl`.
- Keep `:dev` and `:test` strictly as `:extra-paths` aliases.
- Katak currently depends only on `clojure` and `malli` (not `sqlite-jdbc` yet). Defer or isolate production JDK 25 flags (`-XX:+UseCompactObjectHeaders`, `--enable-native-access=ALL-UNNAMED`) into a single opt-in `:runtime` alias rather than duplicating them or setting global `JAVA_TOOL_OPTIONS` (which would bleed into MCP and language servers).
- **JDK 20+ interruption caveat:** An MCP evaluation timeout does not guarantee halting an uncooperative CPU loop in the target JVM unless JVMTI self-attach (`-Djdk.attach.allowAttachSelf`) is enabled. Keep self-attach disabled and design Katak's future game-tree searches and bot benchmarks with cooperative cancellation/time budgets.

### 8. `devenv` Process vs. Script & `enterTest` Behavior
- **`processes.nrepl` vs `devenv test`:** `devenv test` automatically starts and stops all configured `processes.*` in the active profile. Adding `processes.nrepl` to `dev` would force `devenv test` to start a JVM and require network/warm Maven caches. Prefer `scripts.katak-nrepl` initially (a future `processes.nrepl` can be gated with `!config.devenv.isTesting` or placed in an opt-in profile).
- **`enterTest` composition:** `enterTest` uses `lib.types.lines` and concatenates cleanly across base + active profiles (`prod`, `build`, `dev`, `web`). Keep `enterTest` fast and offline-safe; run live nREPL/MCP verification as a separate integration check.
- **Exact CLI pin:** `devenv.yaml` specifies `require_version: "2.5.0"`, which is enforced strictly by the installed `devenv` module and should be documented for onboarding.

### 9. Loopback Security & `.nrepl-port` Lifecycle
- `nrepl.cmdline` (`1.8.0`) defaults to `127.0.0.1` and ephemeral port `0`, writes `.nrepl-port` in CWD, and cleans it up via `File.deleteOnExit`.
- Passing `--bind 127.0.0.1 --port 0` explicitly in `:nrepl` documents the loopback-only security boundary (plain nREPL executes arbitrary code as the running user—never expose publicly or enable in `prod`) and prevents unvalidated CLI arg overrides in `katak-nrepl`.
- Abrupt kills (`SIGKILL`) can leave stale `.nrepl-port` files; `list_nrepl_ports` validates liveness, and single-owner discipline prevents cross-JVM `.nrepl-port` clobbering.

---

## Recommended Configuration Blueprint

### `deps.edn`
```clojure
{:paths ["src/shared" "src/server" "src/client" "resources"]

 :deps
 {org.clojure/clojure {:mvn/version "1.12.8"}
  metosin/malli       {:mvn/version "0.20.4"}}

 :aliases
 {:dev
  {:extra-paths ["dev"]}

  :test
  {:extra-paths ["test"]}

  :nrepl
  {:extra-deps {nrepl/nrepl {:mvn/version "1.8.0"}}
   :main-opts  ["-m" "nrepl.cmdline"
                "--bind" "127.0.0.1"
                "--port" "0"]}

  :mcp
  {:extra-deps
   {io.github.bhauman/clojure-mcp
    {:git/tag "v0.7.0"
     :git/sha "bbb0a9f37fd5423d62a66d0b7efaf724993a4e64"}}
   :exec-fn clojure-mcp.main/start}}}
```
*(Optional later when `sqlite-jdbc` or benchmarks land: add a single `:runtime {:jvm-opts ["-XX:+UseCompactObjectHeaders" "--enable-native-access=ALL-UNNAMED"]}` alias, and keep future `:test-runner` / `:cider` / `:cljs` aliases separate from `:test` and `:nrepl`.)*

### `devenv.nix` (additions strictly in `build` / `dev`)
- `profiles.build.module`: offline-safe `enterTest` verifying `clojure`, `clj-kondo`, `bb`.
- `profiles.dev.module`:
  - Add `lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.lsof ]` to `packages`.
  - Add `scripts.katak-nrepl` (`cd "$DEVENV_ROOT" && exec "$DEVENV_PROFILE/bin/clojure" -Srepro -M:dev:test:nrepl`).
  - Add `scripts.katak-mcp` (`cd "$DEVENV_ROOT" && exec "$DEVENV_PROFILE/bin/clojure" -Srepro -T:mcp :config-profile :repl`).
  - Offline-safe `enterTest` verifying `clojure-lsp`, `rg`, `katak-nrepl`, `katak-mcp` (and `lsof` on Linux).

### `.clojure-mcp/config.edn`
```clojure
{:start-repl-hint "devenv --no-tui -P dev shell -- katak-nrepl"
 :cljfmt false}
```

### Non-`direnv` MCP Client Invocation Pattern
```bash
cd /path/to/katak
exec devenv --no-tui -P dev shell -- katak-mcp
```
Prewarm deps once before first GUI client launch (`clojure -Srepro -P -M:dev:test:nrepl` and `clojure -Srepro -P -T:mcp`) to avoid client startup timeouts, and verify `devenv --no-tui -P dev shell -- true` produces zero stdout bytes.

### Future-Proofing Deferred Intentionally
- **`shadow-cljs` (`web` profile):** Defer until web work begins; run with `-P dev -P web`, keep `.nrepl-port` for the backend JVM, and target the CLJS nREPL explicitly via `clojure_eval`'s `port` parameter.
- **`dev/user.clj` & `.clj-kondo/config.edn`:** Defer until actual source namespaces, macros, or dev helpers exist.
- **CIDER middleware (`:cider`):** Defer until an Emacs/Calva/Conjure workflow requires it (`clojure-mcp` needs only plain `nrepl`).

---

## Verification Checklist (When Implementing)
1. **Profile smoke tests:** `devenv --no-tui -P {prod,build,dev,web} test` and `-P dev -P web test`.
2. **Prewarm & stdout check:** `clojure -Srepro -P -M:dev:test:nrepl`, `clojure -Srepro -P -T:mcp`, and verify zero stdout bytes from `devenv --no-tui -P dev shell -- true`.
3. **Live MCP + PID persistence test:**
   - Start `katak-nrepl` -> verify `.nrepl-port`.
   - Launch `katak-mcp` from outside `direnv` -> confirm 3-tool allowlist (`list_nrepl_ports`, `clojure_eval`, `paren_repair`).
   - Confirm `list_nrepl_ports` identifies Katak's directory.
   - Evaluate cwd, Java 25, Clojure 1.12.8, JVM PID, `clj-mcp.repl-tools`, and `malli.core`.
   - Restart MCP and confirm the target Katak JVM PID is **unchanged** (proving single-owner nREPL with no duplicate JVM).
   - Verify `paren_repair` on a disposable malformed file produces delimiter-only fixes.
   - Stop `katak-nrepl` cleanly and verify `.nrepl-port` removal.
