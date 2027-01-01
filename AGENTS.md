# Katak Agent Guide

## Version Control

This project uses Jujutsu on top of Git. `jj --help` is available if you would like to learn more.

## Notes & Context

`./context/` is dedicated to the written context for this project, such as notes, specifications, task descriptions, plans, ideas, and research. Disregard the outdated contents of `./context/archive` and the disorganized generated contents of `./context/llm-notes` unless a task specifically calls for the contents of these folders.

## REPL-Driven Development (`clojure-mcp`)

This project integrates with `bhauman/clojure-mcp` (`:repl` profile: `list_nrepl_ports`, `clojure_eval`, `paren_repair`), pinned in `deps.edn` under `:mcp` and wrapped by `katak-mcp`.

### Single-Owner nREPL Workflow
- **Start the project nREPL:** Run `katak-nrepl` (or `devenv --no-tui -P dev shell -- katak-nrepl`). It binds `127.0.0.1` on an ephemeral port (`--port 0`), writes `.nrepl-port`, and deletes it on clean shutdown.
- **Discover before evaluating:** Call `list_nrepl_ports` first and verify that the target port's project directory (`cwd`) matches your active checkout/worktree—`list_nrepl_ports` scans all local nREPLs across the machine.
- **Do not spawn duplicate nREPLs:** Keep one `katak-nrepl` owner per checkout/worktree; multiple MCP clients and editors can share it via separate nREPL sessions.
- **Reloading code:** After editing a namespace, run `(require 'katak.some-ns :reload)` in `clojure_eval`. Remember that `:reload` does **not** remove deleted vars or recursively reload downstream namespaces.
- **Restart after classpath changes:** Restart `katak-nrepl` whenever `deps.edn` or classpath roots change.
- **REPL vs. fresh-process verification:** Use `clojure_eval` for fast exploration and feedback, and run fresh-process tests/linting (`clj-kondo`) as the authoritative verification pass.

### Delimiters & Formatting
- `clojure_eval` attempts automatic delimiter repair on submitted forms, so a successful evaluation does not guarantee the file on disk parses cleanly.
- `paren_repair` is available if a Clojure file gets unbalanced delimiters. `.clojure-mcp/config.edn` sets `:cljfmt false` so repairs stay focused on delimiters—always inspect diffs after calling `paren_repair`.

### Runtime & Interruption Notes (JDK 25)
- On JDK 20+, an nREPL/MCP timeout does not guarantee halting an uncooperative CPU loop inside the target JVM. Keep searches, simulations, and benchmarks bounded with explicit step/time budgets rather than relying on nREPL interrupt.

