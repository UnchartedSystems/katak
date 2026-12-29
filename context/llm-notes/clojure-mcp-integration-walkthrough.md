# `clojure-mcp` Reproducible Integration Walkthrough

Date: 2026-12-29
Related Audit: [clojure-mcp-integration-audit.md](./clojure-mcp-integration-audit.md)

## Changes Made

1. **[deps.edn](../../deps.edn)**
   - Added composable `:dev` (`:extra-paths ["dev"]`) and `:test` (`:extra-paths ["test"]`) classpath aliases without duplicating `:jvm-opts`.
   - Added `:nrepl` (`nrepl/nrepl 1.8.0`) explicitly bound to loopback on an ephemeral port (`--bind 127.0.0.1 --port 0`).
   - Added repo-pinned `:mcp` tool alias (`io.github.bhauman/clojure-mcp` `v0.7.0`, SHA `bbb0a9f37fd5423d62a66d0b7efaf724993a4e64`, `:exec-fn clojure-mcp.main/start`) for isolated Clojure CLI tool-mode (`-T:mcp`) execution.

2. **[devenv.nix](../../devenv.nix)**
   - Added offline-safe `enterTest` checks in `profiles.build.module` verifying `clojure`, `clj-kondo`, `bb`, and `git`.
   - Added Linux-only `pkgs.lsof` in `profiles.dev.module.packages` (required by `clojure-mcp v0.7.0`'s `list_nrepl_ports` process scanner).
   - Added dev-only scripts `katak-nrepl` (`cd "$DEVENV_ROOT" && exec "$DEVENV_PROFILE/bin/clojure" -Srepro -M:dev:test:nrepl`) and `katak-mcp` (`cd "$DEVENV_ROOT" && exec "$DEVENV_PROFILE/bin/clojure" -Srepro -T:mcp :config-profile :repl`).
   - Added offline-safe `enterTest` checks in `profiles.dev.module` verifying `clojure-lsp`, `rg`, `katak-nrepl`, `katak-mcp` (and `lsof` on Linux).
   - Kept `prod`, `web`, and `outputs.prod-runtime` untouched.

3. **[.clojure-mcp/config.edn](../../.clojure-mcp/config.edn)**
   - Configured `:start-repl-hint "devenv --no-tui -P dev shell -- katak-nrepl"` (deliberately omitting `:start-nrepl-cmd` so MCP does not spawn duplicate nREPL JVMs or overwrite `.nrepl-port`).
   - Set `:cljfmt false` so `paren_repair` repairs delimiters surgically without reformatting whole files.

4. **[AGENTS.md](../../AGENTS.md)**
   - Documented `devenv` profiles (`dev`, `build`, `prod`, `web`, `require_version: "2.5.0"`), single-owner `katak-nrepl` workflow, `list_nrepl_ports` worktree `cwd` verification, `:reload` caveats, `paren_repair` diff inspection, JDK 25 cooperative cancellation note, and non-`direnv` MCP client configuration.

5. **[clojure-mcp-integration-audit.md](./clojure-mcp-integration-audit.md)**
   - Recorded the full evaluation, Codex (`gpt-6.3-astra`) peer review findings, traps avoided, and verification checklist as persistent version-controlled context.

---

## Verification & Validation Results

| Check | Command / Method | Result |
| :--- | :--- | :--- |
| **All `devenv` profile smoke tests** | `devenv --no-tui -P {prod,build,dev,web} test` and `-P dev -P web test` | **PASS** — all 5 profiles exited 0; inspected generated `enterTest` scripts in `.devenv/profiles/{build,dev}/gc/test-devenv-config-test` and confirmed `dev` + `build` + `base` assertions all concatenated and ran |
| **`devenv shell` stdout hygiene** | `devenv --no-tui -P dev shell -- true \| wc -c` | **PASS** — `0` bytes on stdout (all `devenv` status lines go to stderr, preserving clean MCP JSON-RPC framing) |
| **Dependency prewarm (`-Srepro`)** | `clojure -Srepro -P -M:dev:test:nrepl && clojure -Srepro -P -T:mcp` | **PASS** — resolved and cached `metosin/malli 0.20.4`, `nrepl/nrepl 1.8.0`, and `io.github.bhauman/clojure-mcp v0.7.0` |
| **Single-owner `katak-nrepl` startup** | `devenv --no-tui -P dev shell -- katak-nrepl` | **PASS** — bound `127.0.0.1:63362` and wrote `63362` to `.nrepl-port` |
| **Live `list_nrepl_ports` + `clojure_eval`** | Called MCP tools against running `katak-nrepl` | **PASS** — discovered the repository root on `localhost:63362 (clj)`; evaluated `:java "25.0.5.1"`, `:clojure "1.12.8"`, `:pid 43118`, `:helpers? true` (`clj-mcp.repl-tools`), and `malli.core/validate` (`true`) |
| **Non-`direnv` `katak-mcp` stdio + PID persistence** | Spawned `devenv --no-tui -P dev shell -- katak-mcp` twice with minimal `PATH` (`/usr/bin:/bin:/usr/sbin:/sbin:~/.nix-profile/bin`), strict JSON-RPC stdout parsing | **PASS** — zero stray stdout bytes, exact 3-tool allowlist (`list_nrepl_ports`, `clojure_eval`, `paren_repair`), and identical target JVM `:pid 43118` across both MCP startups (confirming no duplicate JVM) |
| **`paren_repair` with `:cljfmt false`** | Ran `paren_repair` via `katak-mcp` on disposable malformed `.clj` with extra whitespace | **PASS** — added missing `)` (`Status: Fixed [delimiter-fixed]`) while preserving existing whitespace untouched; temporary file deleted afterward |
| **Stale `.nrepl-port` & graceful `SIGTERM` cleanup** | Verified stale `.nrepl-port` after abrupt kill (`list_nrepl_ports` -> `0 servers`) and graceful `SIGTERM` shutdown | **PASS** — graceful shutdown auto-removed `.nrepl-port` via JVM exit hook and left zero running nREPL processes |

---

## Quick Usage Reference

- **Start the project nREPL (one owner per checkout/worktree):**
  ```bash
  katak-nrepl
  # or from outside direnv:
  devenv --no-tui -P dev shell -- katak-nrepl
  ```
- **Launch the repo-pinned `clojure-mcp` server from a non-`direnv` MCP client:**
  ```bash
  cd /path/to/katak
  exec devenv --no-tui -P dev shell -- katak-mcp
  ```
