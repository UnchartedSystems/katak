# Architectural Assessment of Katak (`architecture.md`)

> **Document Status & Provenance**: This assessment evaluates [architecture.md](../notes/architecture.md) against the existing repository configuration and notes ([vision.md](../notes/vision.md), [db-fixes.md](../notes/db-fixes.md), [readme.md](../../readme.md), [deps.edn](../../deps.edn), [devenv.nix](../../devenv.nix), [AGENTS.md](../../AGENTS.md), and [.clojure-mcp/config.edn](../../.clojure-mcp/config.edn)).
>
> **How to read this document**:
> - **Part I (§1–§5)** is the architectural assessment (coherence, tensions, missing questions, latent benefits, and phased roadmap).
> - **Part II (§6)** is the complete technical reference answering every `"investigate this"` note, problem, and open question from `architecture.md`.
> - **Appendix (§7)** summarizes the independent peer review by `gpt-6.3-astra` (`max` reasoning effort) and how its findings were integrated.
> - **Established facts** refer to what is currently committed in the repo; **recommendations** and **options** are explicitly labeled so exploratory ideas are not mistaken for locked-in commitments.
> - Code/config snippets are labeled either **`[Verified]`** (empirically checked against the repo's pinned toolchain during peer review) or **`[Illustrative]`** (conceptual blueprints to verify with executable fixtures before adopting).

---

## Executive Summary

Your core architectural thesis — **a pure-data CLJC game engine and notation core, wrapped in a lightweight `:local/root` modular monorepo with explicit Malli-specced boundaries and layered automated verification** — is fundamentally sound for a solo + 80:20 LLM:Human project that also treats modular software development as an explicit experiment ([readme.md](../../readme.md)).

The most important risks are **not** in the core paradigm; they sit in five concrete places where the ideas currently pull against each other or leave high-impact decisions unmade:

1. **Shared data representation vs. module encapsulation**: Pure immutable game-state maps flowing across every module are a superpower *only* if you explicitly decide whether game state is a **public, stable data contract** or an **opaque value accessed through query functions**. Namespace linters (`clj-kondo`, `clj-depend`) cannot prevent callers from coupling to internal map keys like `(get-in state [:board r c])`.
2. **Tooling checks vs. actual guarantees**: Several mechanisms often assumed to be hard guarantees are narrower than they look — `tools.deps` does *not* reject cyclic `:local/root` declarations, Cognitect's `test-runner` exits `0` when zero tests are discovered, default Malli instrumentation throws exceptions that break `{:ok false :error ...}` contracts, and a subprocess is an execution boundary rather than a full sandbox.
3. **Correlated errors in an 80:20 LLM:Human workflow**: If the same model derives rules interpretation, implementation, generators, and properties from ambiguous prose, all of them can agree on the same wrong game rule. Human review is highest-leverage on **independent, hand-adjudicated fixtures** and invariant design rather than boilerplate code.
4. **Over-building monorepo automation before proving the CLJC core**: Building multi-module workspace scripts before a single line of Katak rules runs on both JVM and Node delays validating the riskiest technical assumption (true cross-runtime CLJC equivalence) while creating custom glue you may not need yet.
5. **Benchmark experimental validity & bot trust boundaries**: [vision.md](../notes/vision.md) defines two very different benchmarks (LLMs *playing* Katak vs. LLMs *writing Katak bots*). Running untrusted generated bots in-process collides with JDK 25's inability to forcibly kill runaway CPU loops ([AGENTS.md](../../AGENTS.md)), and Bradley–Terry ratings require deliberate experimental design (seat swaps, draws, forfeits, undefeated competitors, provider drift).

---

# Part I: Architectural Assessment

## 1. Where the Ideas Cohere

### 1.1 Pure Functional Core End-to-End (CLJC + Malli + Replicant)
This is the strongest structural alignment in the design:
- **Pure CLJC engine + notation** models game positions, moves, and transcripts as immutable Clojure values.
- **Malli** models schemas *as data* across CLJ and CLJS without requiring mutable global registries.
- **Replicant** renders UI *as pure data* (hiccup) from pure state transitions, avoiding hidden component-local lifecycle state.
- **Property-based & fixture testing** works naturally on pure functions over immutable data.

Because every layer speaks plain EDN maps, vectors, and keywords, translation friction between engine, notation, persistence, wire payloads, CLI, web UI, and tests stays low.

### 1.2 Architecture as an Outer-Loop Guardrail for Coding Agents
Designing module boundaries primarily to constrain LLM coding agents — not just human teams — fits the stated 80:20 workflow well:
- Narrow module facades shrink the context an agent must read before modifying a module.
- Machine-checkable constraints (`clj-kondo`, optional `clj-depend`, Malli boundary validation, isolated tests, executable fixtures) convert architectural intent into fast, deterministic failure signals.
- Persistent, version-controlled context under `context/` keeps specifications reviewable across models rather than trapped in ephemeral chat prompts.

### 1.3 Deployment Profiles Align with App Separation
The committed [devenv.nix](../../devenv.nix) already separates `dev`, `build`, `prod`, and `web`, and builds a lean `outputs.prod-runtime` (`java` + `katak-run` + `sqlite3` + `cacert`) that executes an uberjar. Separating deployable apps (`server`, `cli`, `benchmark`) via `:local/root` ensures the hosted server uberjar does not pull in LLM HTTP clients, CLI formatting libraries, or benchmark statistics dependencies.

### 1.4 De-risking a Future Abstract-Game Benchmarking Library
If you later extract a reusable Clojure abstract-game benchmarking library (match runner, matchmaker, Bradley–Terry rating, transcript logging), keeping Katak's rules in a leaf CLJC module and isolating the benchmark harness behind a small game contract makes extraction far cleaner than untangling a single flat namespace tree.

### 1.5 Pragmatic Experimentation Matches Project Goals
[readme.md](../../readme.md) explicitly states that *evaluating* reproducible Nix/`devenv` builds, `:local/root` modularity, Replicant, and 80:20 agentic workflows is a first-class goal of Katak — not merely incidental overhead. Choosing composable standard primitives (`tools.deps`, `tools.build`, `clj-kondo`, `babashka`) fits both the learning objective and the desire to understand every moving part.

---

## 2. Where the Ideas Do NOT Cohere (Tensions & Mismatches)

### 2.1 The Fundamental Tension: Shared Data Representation vs. Encapsulation
`architecture.md` simultaneously aims for:
1. Plain immutable game data flowing across engine, notation, server, CLI, benchmark, and Replicant UI.
2. Strict interface-only module boundaries enforced by static analysis.
3. Shared Malli schemas defining data contracts.
4. Freedom to refactor module internals safely.

**Where these clash:** A downstream caller can strictly obey the namespace rule (requiring *only* `katak.engine.interface`) and still write:
```clojure
;; Passes every namespace-dependency linter, yet tightly couples to board layout!
(get-in state [:board row col :piece])
```
Malli can even *reinforce* this coupling by publishing internal representation details as part of the public schema. Changing the board representation later (e.g., nested vectors to flat array or map) breaks callers without `clj-kondo` or `clj-depend` raising a single warning.

**Resolution:** Decide deliberately — and document in your first spec — whether `State` is:
- **A documented, stable public data contract** (recommended initially for Katak, where you explicitly separate *stable domain data*, *derived caches/indexes*, *search-specific representations*, and *serialized representations*, and accept evolving the public contract consciously), **or**
- **An opaque value** manipulated exclusively via query functions exported by `katak.engine.interface`.

### 2.2 DIY Workspace Tooling vs. Pragmatic Lightweight Modularity
Polylith actually *does* use `:local/root` under the hood and supports CLJ, CLJC, and CLJS; the real comparison isn't "Polylith can't do CLJS," it's **how much workspace machinery Katak benefits from owning itself**.

Look at the custom glue `architecture.md` already contemplates:
- Root umbrella `deps.edn` mirroring module coordinates and test paths.
- `bb check-deps` to audit version drift and DAG rules across `deps.edn` files.
- `bb test:isolated` to test every module independently under `-Srepro`.
- Parameterized root `build.clj` using `b/with-project-root`.
- Architectural linting (`clj-kondo` / `clj-depend`).

Each piece is modest on its own, **but building all of them before any Katak code exists contradicts your pragmatic "keep friction low" instinct**. Keep the module count small (coarse domain modules, not micro-bricks) and introduce each piece of workspace automation only when the problem it prevents actually appears.

### 2.3 Umbrella Dev Classpath vs. Hard Module Isolation
A root umbrella `deps.edn` lets `katak-nrepl` (and `clojure-lsp`) navigate and evaluate the entire repository in one JVM. *(Note: `katak-mcp` itself runs in a separate JVM via `-T:mcp` with its own tool classpath and connects to `katak-nrepl` over nREPL — they do not share a JVM classpath.)*

**The tension:** Inside the umbrella `katak-nrepl` JVM, an agent running `clojure_eval` has **every module and every dependency** on its classpath:
- Requiring a sibling's internal namespace or an undeclared dependency succeeds interactively in the REPL and only fails later under static linting or isolated testing.
- Adding or changing a module's `deps.edn` requires restarting `katak-nrepl` ([AGENTS.md](../../AGENTS.md)).
- `(require '... :reload)` not only leaves deleted vars behind ([AGENTS.md](../../AGENTS.md)), it also leaves **stale compiled values** behind whenever a namespace captures function values at load time (for example, precompiled Malli validators or facade `def`s that bind another namespace's function directly rather than calling through a var!).

**Resolution:** Treat the umbrella nREPL as a fast interactive scratchpad, never as proof of module isolation. Make fresh-process verification (`clj-kondo`, tests, and later isolated module tests) the authoritative gate.

### 2.4 Current Committed Layout (`deps.edn`) vs. Modular `:local/root` Layout
Currently, [deps.edn](../../deps.edn) uses a runtime-split single-project layout:
```edn
{:paths ["src/shared" "src/server" "src/client" "resources"] ...}
```
Splitting by *runtime* (`src/server`) lumps the correspondence server, SQLite layer, CLI viewer, and benchmark harness together — directly working against your goal of keeping production server dependencies lean. At the same time, jumping straight to 6–8 `:local/root` modules before writing the rules of Katak risks carving module boundaries in the wrong places. A gradual step (e.g., starting with one `modules/engine` `:local/root` + root project) exercises `tools.deps` immediately without premature fragmentation.

### 2.5 Correlated Errors in the 80:20 Agentic Loop
`architecture.md` leans heavily on Malli schemas + property/behavior tests as guardrails for LLM-authored code. That is genuinely useful, **but only if the tests are not correlated with the implementation's blind spots**:
- If an LLM derives rules interpretation, engine implementation, test generators, and properties from the same slightly ambiguous English description, all four can pass while implementing the wrong rule.
- For example, `(every? #(ok? (apply-move s %)) (legal-moves s))` passes happily even if `legal-moves` forgets an entire class of legal moves!

**Resolution:** Focus the human 20% on **independent sources of correctness**:
- Hand-authored, human-adjudicated positions with complete enumerated legal moves.
- Explicit edge-case rulings for ambiguous game situations.
- Small game trees with known node counts (perft-style counts).
- Reviewing edits to those fixtures independently of implementation PRs.

### 2.6 Pure Portable CLJC Engine vs. Bot Search & JS Runtime Edge Cases
- **Premature optimization warning:** Until Katak's rules exist and you have measured branching factor and node throughput, assume idiomatic immutable CLJC is fast enough for rules, UI, CLI, notation, and LLM-playing benchmarks.
- **Real cross-runtime pitfalls to guard against early:**
  - Ordinary JS `Number` has 53 bits of exact integer precision, and JS bitwise operators (`& | ^ << >>`) truncate operands to **signed 32-bit integers** (whereas JVM Clojure defaults to 64-bit `long`; JS does have `BigInt`, but it is not interoperable with ordinary Clojure numeric operators without explicit handling).
  - **CLJS `clj->js` drops keyword namespaces by default** (using `name`): `{:engine/version 1 :notation/version 2}` silently collapses into `{"version": ...}`! Avoid raw `clj->js` on namespaced maps at serialization boundaries.
- If a future search bot genuinely needs a specialized fast board representation (e.g., bitboards or primitive arrays), keep the **authoritative rules engine** simple and portable in CLJC, let the bot keep its own internal search representation, verify equivalence via differential testing in dev, and validate only the **selected move** against the authoritative engine at the match boundary (validating every simulated search ply against the pure engine would negate the speedup).

### 2.7 Untrusted Bot Execution vs. In-Process JVM Execution
[vision.md](../notes/vision.md) includes a **bot-programming benchmark**, while [AGENTS.md](../../AGENTS.md) explicitly warns that on JDK 20+, uncooperative CPU loops inside a JVM cannot be forcibly halted. Running LLM-generated bot code in-process inside the benchmark JVM risks unkillable runaway threads, heap/GC interference with opponents, timing noise, and full access to the host JVM/filesystem/env.

Equally important: **a subprocess alone is NOT a full sandbox**. Java's `ProcessBuilder` inherits the parent process environment (including API keys!) by default and shares the user's filesystem and network access unless explicitly restricted.

### 2.8 `devenv` Profiles (`-Srepro`) vs. Node/CLJS Tooling
- [devenv.nix](../../devenv.nix) keeps `nodejs` and `pnpm` in the opt-in `web` profile, and puts `clojure-lsp` only in `dev` (not `build`).
- Consequently, any CI or `build`-profile script that runs Node CLJS tests needs `nodejs` provisioned (either by combining `devenv -P build -P web` or adding `nodejs` to `build` once CLJS tests exist), and any CI check using `clj-depend` needs `clj-depend` (or `clojure-lsp`) explicitly provisioned in `build`.
- Also, invoking `shadow-cljs` through its npm wrapper with `{:deps true}` delegates to `clojure` without automatically adding `-Srepro`. Launching `shadow-cljs` directly via `clojure -Srepro -M:cljs -m shadow.cljs.devtools.cli ...` preserves `-Srepro` cleanly.

---

## 3. Missing Open Questions & Unseen Problems

These high-impact questions are not yet captured in `architecture.md`:

### 3.1 What Constitutes a Complete Katak Game State vs. Position vs. Transcript?
Before committing to notation or persistence shapes, explicitly establish whether a Katak position requires:
- Board occupancy + side to act only, or also
- Pending multi-step actions, history-dependent rights/counters, repetition tracking, or turn counters.

Crucially, **a position snapshot and a complete match transcript are different artifacts**: a position string may reproduce a move-legality bug while omitting move history needed to reproduce a repetition rule or an administrative dispute.

### 3.2 Engine Rules vs. Match Administration
Keep these two layers strictly separate from day one (especially before designing a reusable game protocol):

| Authoritative Engine (`katak.engine`) | Match Administration (`server` / `match-runner`) |
| :--- | :--- |
| Legal move generation | Authenticated player identity |
| Position transition (`apply-move`) | Turn authorization (is *this user* White?) |
| Rules-defined termination & outcome | Resignation, clock timeout, forfeit, disqualification |
| Position validity | Duplicate, out-of-order, or stale move submissions |

A match can terminate **administratively** (resignation, timeout, forfeit) while the underlying board state still has legal moves! Treating engine termination and match termination as the same concept breaks both server logic and engine invariants.

### 3.3 Persistence, SQLite / `next.jdbc` Realities, & Move Idempotency
[db-fixes.md](../notes/db-fixes.md) gives a solid starting point (`WAL`, single-writer pool, `busy_timeout`, `BEGIN IMMEDIATE`, Litestream), **but several critical gaps remain between `db-fixes.md` and a correct correspondence server**:

1. **Application-level move command contract**: `BEGIN IMMEDIATE` only prevents SQLite lock-upgrade errors — it does not protect against lost HTTP responses, client retries, or stale browser tabs. Model submissions with an explicit optimistic concurrency & idempotency contract:
   ```clojure
   ;; [Illustrative]
   {:game-id          game-id
    :expected-version 17      ;; rejects stale tab / race cleanly
    :request-id       req-id  ;; idempotency key for safe retries
    :move             move}   ;; acting player derived from auth session, never trusted from body
   ```
2. **Event log + materialized snapshot + version tags**: Store both the append-only move log (for full replay/audit) and the current materialized state + `version` + `:engine/version` + `:notation/version`. Note that `:engine/version` alone does not make old games replayable after breaking rule changes — you also need either preserved historical semantics, an explicit migration strategy, or materialized per-ply replay data.
3. **Important SQLite / `next.jdbc` / Xerial `sqlite-jdbc` gotchas**:
   - **`next.jdbc` + `BEGIN IMMEDIATE`**: `next.jdbc/with-transaction` disables auto-commit, which causes Xerial `sqlite-jdbc` to begin a transaction according to its configured `transaction_mode` (`DEFERRED` by default). Blindly issuing a manual `BEGIN IMMEDIATE` inside `with-transaction` can conflict with Xerial's managed transaction — configure Xerial's transaction mode (`SQLiteConfig$TransactionMode/IMMEDIATE` / JDBC URL parameter) or manage explicit SQL transactions cleanly and test it directly.
   - **Data-value errors do NOT trigger JDBC rollback!** If a handler returns `{:ok false :error ...}` normally inside `next.jdbc/with-transaction`, **any preceding SQL writes in that transaction will COMMIT** unless you explicitly roll back (e.g., via `(.setRollbackOnly ...)` / throwing a dedicated rollback sentinel caught outside the transaction) or validate pure engine legality *before* issuing any writes.
   - **`:memory:` SQLite cannot test WAL concurrency**: Ordinary `:memory:` SQLite DBs are private to a single connection and ignore WAL mode. Test WAL + concurrent move submissions against a **temporary file** using separate connections.
   - **WAL durability & busy handling**: Even with WAL + `busy_timeout`, `SQLITE_BUSY` can still occur under contention; `PRAGMA synchronous = NORMAL` trades potential loss of the last committed transaction on sudden OS power loss for write speed (choose `FULL` vs. `NORMAL` deliberately).
   - **Bundled SQLite version mismatch**: The `sqlite3` CLI installed by `devenv.nix` is *not* the SQLite library used by your JVM server — Xerial `sqlite-jdbc` bundles its own native SQLite shared library. Always inspect `SELECT sqlite_version()` through the JDBC connection itself.
   - **Transactional outbox for email notifications**: Never call an external email API inside the single-writer SQLite transaction. Insert an outbox row atomically with the move and deliver asynchronously with idempotency keys.
   - **Migrations & graceful shutdown**: Plan forward-only schema migrations (`PRAGMA user_version` or `migratus`) and clean WAL checkpointing on `SIGTERM`.

### 3.4 Specifying Determinism Across CLJ & CLJS
Pure functions can still diverge observably between JVM and JS unless you define the contract explicitly:
- Is `legal-moves` ordering part of the contract (e.g., canonical sorted order), or an unordered set? (A deterministic bot taking `(first (legal-moves s))` will diverge between JVM and JS if set/map iteration order differs!)
- How are ties broken in bots or matchmaking?
- Never call `rand`, `System/currentTimeMillis`, `js/Date.now`, or `random-uuid` inside pure CLJC modules — inject seeds/PRNG state, clocks, and ID generators from the imperative shell.
- For **CLJ-vs-CLJS differential testing**, generate a corpus of **actual concrete moves** once and replay that exact corpus on both JVM and Node, comparing canonical domain states after every ply. Sharing only a PRNG seed is weaker because generator libraries, versions, and map traversal orders can diverge.

### 3.5 Experimental Validity of the Two Benchmarks
[vision.md](../notes/vision.md) defines two distinct experiments — (A) **LLMs playing Katak** and (B) **LLMs programming Katak bots** — and experimental design matters as much as software plumbing:
- **Seat fairness**: Swap first/second player in paired games; decide whether identical deterministic rematches add information or just duplicate noise.
- **Outcomes & failures**: Define how draws, illegal moves (retry limit vs. immediate forfeit), timeouts, and transient LLM provider 429/5xx outages affect match results vs. ratings (separating *model failure* from *infrastructure failure*).
- **Bradley–Terry pitfalls**: Plain Bradley–Terry MLE diverges (`+∞` / `-∞`) when any competitor is undefeated or winless, and struggles with disconnected comparison graphs or strong first-player bias — plan for regularization / Bayesian priors (e.g., Davidson/home-advantage extensions for draws and first-player advantage) and confidence intervals.
- **Experimental controls**: Log exact model IDs, provider versions, reasoning effort, prompts, system instructions, retry counts, token usage, latency, and (for bot programming) equal compute/time/dependency budgets.
- **Auditability vs. reproducibility**: Nix + `-Srepro` + immutable transcripts make benchmark runs *auditable* and local bot runs reproducible, **but cannot make a changing hosted commercial LLM API deterministically reproducible**.
- **Checkpointing & budgets**: Persist match results incrementally with cost/token caps so a crash or rate limit mid-tournament resumes cleanly.

### 3.6 Trust Boundaries for LLM-Generated Bots & Safe Logging
Before executing LLM-generated bot code:
- **Subprocess hardening**: Clear inherited environment variables (`(.clear (.environment pb))`) so API keys/secrets don't leak into bots; isolate filesystem visibility, disable network access, cap CPU/wall-clock/memory/process count/stdout bytes, handle blocking pipes and malformed protocol frames cleanly, and kill process trees on timeout.
- **Build-phase isolation too**: If the bot-programming benchmark compiles or installs dependencies for LLM-authored bots, isolate the build step as well as the execution step!
- **Safe server/benchmark logging**: Do **not** blindly dump raw `ex-data` to logs across HTTP/auth/LLM boundaries — `ex-data` frequently contains Authorization headers, cookies, API keys, PII, or giant raw LLM payloads. Log allowlisted structured fields (e.g., `request-id`, `game-id`, `:type`, sanitized metadata) and redact sensitive keys by default.

### 3.7 Where Does the Game-Agnostic Seam Live?
If you intend to extract an abstract-game benchmarking library later, decide *before* writing the benchmark runner whether `benchmark` depends directly on `katak.engine` or on a small game-contract namespace (e.g., `initial-state`, `current-player`, `legal-moves`, `apply-move`, `terminal?`, `outcome`, `render`, `parse-move`). Wait until you actually start Stage 4 (the benchmark) to design this contract — designing a generic protocol before you have even one concrete game almost always guesses the wrong abstraction.

### 3.8 Client–Server Wire Format & Coercion
- For the CLJS correspondence web app: **Transit** (fast, compact, natively preserves namespaced Clojure keywords, sets, UUIDs, and instants in both CLJ and CLJS) or **EDN** (simpler to inspect initially, slightly heavier to parse in JS). Avoid raw JSON + `clj->js` for internal CLJS↔CLJ payloads to sidestep keyword-namespace mangling.
- For external HTTP bot/agent APIs: **JSON** with explicit Malli decoding (`mt/json-transformer {::mt/keywordize-map-keys true}`) followed by explicit schema validation.

### 3.9 Populating the Blank Open Questions Under `"Interfaces as the only entry-point to modules"`
`architecture.md` left an empty bullet under this section. The concrete decisions to settle there are:
1. **Namespace convention**: e.g., `katak.<mod>.interface` (or `api`) as the sole public facade; all other namespaces under `katak.<mod>.*` are private to that module.
2. **Data contract policy**: Public data shapes vs. opaque values (§2.1).
3. **Who owns schemas**: Each module exports its public Malli schema map from its interface so callers compose against the owner's schemas instead of duplicating definitions.
4. **Test targeting**: Test modules primarily through their public interfaces (black-box behavior & property tests) so agents can refactor internals freely, using white-box tests selectively for tricky internal algorithms.
5. **Malli instrumentation boundary**: Keep strict precondition instrumentation aligned with each function's documented error contract (§6.2, §6.10).

### 3.10 The Truncated `"Dependency"` Problem Bullet
In `architecture.md` under *Problems*, the third bullet cuts off at `- Dependency`. Three distinct dependency hazards exist in a `:local/root` monorepo, corresponding to **three different graphs**:
1. **Declared `deps.edn` module graph** (cycles are *not* rejected by `tools.deps`! See §6.5).
2. **Actual namespace `require` graph** (enforced by `clj-kondo` / `clj-depend`).
3. **Resolved classpath graph**:
   - **Direct-dep version override / downgrade**: A real example exists in this repo right now — `metosin/malli 0.20.4` brings in `org.clojure/test.check 1.1.3` transitively, so explicitly declaring `org.clojure/test.check 1.1.1` in a module or root `:test` alias actually **downgrades** it because top-level coordinates override transitive ones!
   - **Transitive dependency leakage**: App X depends on Module A, which depends on `next.jdbc`. App X requires `next.jdbc` directly without declaring it in `apps/X/deps.edn`. Even isolated tests for App X won't catch this until Module A drops `next.jdbc`.

---

## 4. Latent Benefits You're Not Describing or Taking Advantage Of

### 4.1 A Permanent Executable Corpus of Katak Positions (Highest-Leverage Asset)
Beyond ad-hoc unit tests, a version-controlled, human-adjudicated corpus of Katak positions + expected legal moves + expected outcomes becomes a multi-purpose backbone powering:
- Unambiguous rules documentation (living examples).
- Regression tests immune to LLM correlated-error drift.
- CLJ-vs-CLJS differential equivalence tests.
- Notation parser/formatter compatibility checks.
- Bot compliance tests before tournaments.
- Worked examples / puzzles in the correspondence web app.
- Future evaluation of new coding agents against your codebase.

### 4.2 Zero-Server Interactive Replays, "What-If" Analysis & Embedded Benchmark Writeups
Because the rules engine and notation compile to CLJS and the UI uses pure-data Replicant:
- **Zero-server replays & analysis**: Download one compact transcript once; scrubbing moves, highlighting legal moves at any ply, and branching *"what if I played X on turn 14?"* run 100% locally in the browser with zero server round-trips.
- **Shareable URL positions**: Compact notation strings can live in URL fragments (`#pos=...`) for puzzles or bug reports without server storage.
- **Live playable benchmark writeups**: Your planned CLJS benchmark writeup inside the web app can embed **interactive, steppable replays of iconic LLM blunders and bot tactics right inside the article**, letting readers step through moves or take over against a bot directly in the browser.

### 4.3 Historical Match Transcripts as Migration & Regression Suites
Once you have a rich archive of real correspondence and benchmark transcripts, every proposed engine revision can be replayed against historical games to pinpoint the **first divergent ply** and classify whether it is a bug fix, intentional rules change, or unintentional regression.

### 4.4 Malli as a Multi-Purpose Contract Source (With Realistic Caveats)
Beyond boundary validation, the same Malli schemas can feed:
1. **Property-test generators** (`malli.generator/generator` -> `test.check`, supplemented by domain-specific reachable-state generators).
2. **Wire coercion** (`malli.transform/json-transformer {::mt/keywordize-map-keys true}` followed by explicit validation).
3. **Human & LLM error feedback** (`malli.error/humanize` explaining why a move or config payload was malformed — useful both in UI forms and when reporting schema errors back to a playing LLM).
4. **Derived LLM JSON Schemas** (`malli.json-schema/transform`) — *with a caveat*: treat generated JSON Schemas as **derived artifacts that must be tested against provider rules** (see §6.10 for tuple/closed-map quirks).

### 4.5 Unified Match Transcript Model Across All Apps
Defining one canonical transcript data schema (engine/notation versions, players/models, moves, administrative outcome, timing/token metadata) lets CLI replay, web replay, Bradley–Terry rating ingestion, and benchmark writeup visualizations consume the exact same artifact without custom converters.

### 4.6 Measuring Your 80:20 Development Methodology Itself
Because [readme.md](../../readme.md) frames Katak as an experiment in agent-assisted software development, your layered verification pipeline can collect lightweight empirical evidence on what actually pays off:
- Time from task spec to passing verification.
- Which verification layer caught each defect (`clj-kondo` vs. unit fixtures vs. property tests vs. Node CLJS vs. human review).
- How often agent-written tests catch a deliberately seeded mutation/defect.
- Human corrections needed per task.

That gives you real data on whether additional modular tooling is earning its keep.

---

## 5. Pragmatic Phasing & Concrete Recommendations

A key trap to avoid is **front-loading monorepo automation while delaying validation of the core CLJC assumption**. Reverse that emphasis: validate a correctly adjudicated, replayable Katak rules slice on **both JVM and Node.js** first, and earn each piece of monorepo infrastructure as distinct apps appear.

| Stage | Build & Verify | Explicitly Defer |
| :--- | :--- | :--- |
| **0. Rules & Data Contract** | Human-adjudicated positions, move/turn/terminal semantics, public vs. internal `State` decision, error vocabulary (`{:ok ...}` vs. `ex-info`). | Generic game protocol, SQLite, uberjar scripts, multi-app build. |
| **1. First Executable CLJC Slice** | Rules + notation namespaces (optionally inside a single `modules/engine` `:local/root` + root dev project to start learning `tools.deps` right away), JVM tests + **Node CLJS tests**, `clj-kondo` (including `:ns-groups`/`:config-in-ns` boundary check), human-adjudicated fixture corpus. | `clj-depend`, `bb check-deps`, multi-module split, `build.clj`. |
| **2. First Complete Local Game** | CLI match runner, replayable transcript format, reachable-state property generators, CLJ-vs-CLJS corpus differential test, deliberately failing test-runner smoke fixture. | Server operations, SQLite, generic benchmark library. |
| **3. First Distinct Applications** | Split into coarse `:local/root` modules/apps (`modules/engine`, `modules/notation`, `apps/cli`, etc.) as actual dependency divergence appears; add `bb check-deps`, isolated tests + prod-classpath load checks, parameterized `build.clj` + packaged artifact smoke test; add `clj-depend` only if the layer graph outgrows `clj-kondo`. | Premature search optimization, elaborate custom workspace frameworks. |
| **4. Benchmark Suite** | Experimental protocol (seat swaps, draws/forfeits, regularized Bradley–Terry), resumable tournament runner, small game-adapter contract if extracting library, hardened subprocess runner for LLM-written bots. | Correspondence web hosting. |
| **5. Correspondence Web App & Prod** | `modules/db` (SQLite + Xerial `IMMEDIATE` mode + migrations + outbox + file-backed concurrency tests), `apps/server` (auth + versioned/idempotent move commands + sanitized error boundary), `apps/web` (Replicant + `shadow-cljs` browser release tests + embedded benchmark writeup). | Infrastructure beyond measured demand. |

---

# Part II: Full Explanations of Every `"Investigate This"` & Open Question

---

## 6.1 `"Investigate 'node cljs test suite'?"`

**What it is:** Compiling and executing your shared `.cljc` tests on Node.js from the CLI (no browser required) so you verify that Katak's rules and notation compile cleanly under ClojureScript and produce identical behavior on a real JavaScript runtime.

**Why `clj-kondo` alone isn't enough:** `clj-kondo` validates syntax, arity, and reader-conditional symbols statically, but does not execute JS semantics (53-bit `Number` precision, 32-bit bitwise ops, regex engines, `js/Error`, collection ordering, or `:advanced` compilation).

**Recommended setup (`shadow-cljs` `:node-test` invoked via Clojure CLI):**
1. Write shared tests in `.cljc` (`[Illustrative]`):
   ```clojure
   (ns katak.engine.interface-test
     (:require #?(:clj  [clojure.test :refer [deftest is testing]]
                  :cljs [cljs.test :refer [deftest is testing]])
               [katak.engine.interface :as engine]))

   (deftest initial-state-has-legal-moves
     (let [s (engine/initial-state)]
       (is (seq (engine/legal-moves s)))))
   ```
2. Add a dedicated `:cljs` alias in `deps.edn` (keeping it separate from `:test-clj` so JVM runner `:main-opts` never collide with `shadow-cljs`) (`[Illustrative]`):
   ```edn
   :aliases
   {:test     {:extra-paths ["test"]
               :extra-deps  {org.clojure/test.check {:mvn/version "1.1.3"}}}
    :test-clj {:extra-deps {io.github.cognitect-labs/test-runner
                            {:git/tag "v0.5.1" :git/sha "dfb30dd"}}
               :main-opts  ["-m" "cognitect.test-runner"]}
    :cljs     {:extra-deps {thheller/shadow-cljs {:mvn/version "3.5.0"}}}}
   ```
3. Configure one `:node-test` build in `shadow-cljs.edn` (`[Illustrative]`):
   ```edn
   {:deps true
    :builds
    {:node-test
     {:target    :node-test
      :output-to "target/cljs-node-tests.js"
      :ns-regexp "^katak\\.(engine|notation).*-test$"}}}
   ```
4. Run both dev (`compile`) and `:advanced` (`release` — which defaults to `:advanced` optimization!) via `clojure -Srepro` directly (`[Illustrative]`; `--test=` CLI flag `[Verified]` against `shadow-cljs 3.5.0`):
   ```bash
   # Fast dev compilation + run on Node:
   clojure -Srepro -M:test:cljs -m shadow.cljs.devtools.cli compile node-test
   node target/cljs-node-tests.js

   # Filter to a single namespace:
   node target/cljs-node-tests.js --test=katak.engine.interface-test

   # Verify :advanced optimization on the same build target:
   clojure -Srepro -M:test:cljs -m shadow.cljs.devtools.cli release node-test
   node target/cljs-node-tests.js
   ```

**Important caveats:**
- Invoking `shadow.cljs.devtools.cli` via `clojure -Srepro` honors `-Srepro` directly and does not require installing the npm `shadow-cljs` wrapper just to run pure Node tests (you will want `package.json`/`pnpm` later when adding npm dependencies for the browser app).
- `devenv.nix` currently places `nodejs` in the opt-in `web` profile — ensure your CI/test shell includes `web` (or move `nodejs` into `build` once Node tests are active).
- Passing `:node-test` in `release` mode proves your pure CLJC engine/notation survives `:advanced` optimization, **not** that browser DOM/npm interop survives it (browser apps still need browser release smoke tests later).

---

## 6.2 `"Error handling, exceptions, and CLJC errors"` (Open Question)

Draw an explicit line between **two fundamentally different failure modes**:

### Category A: Expected Domain / Input Outcomes -> **Structured Data Values (No Exceptions)**
Examples: illegal move, wrong player's turn, game already over, malformed notation string, stale game version.
- Return a closed, Malli-specced result map (`[Illustrative]`):
  ```clojure
  {:ok true  :value next-state}
  {:ok false :error {:category :katak.err/invalid-input
                     :type     :katak.engine/illegal-move
                     :message  "Destination square is occupied by a friendly piece"
                     :data     {:move move :player :black}}}
  ```
- **Why this fits Katak:**
  - Identical in CLJ and CLJS with zero reader conditionals.
  - Machine-readable (`:category` for HTTP status mapping, `:type` for programmatic dispatch, `:message` for UI/LLM feedback).
  - Avoids exception/stack-trace churn when bots or property tests probe invalid inputs.
- **Two important caveats to design around:**
  1. **Both `{:ok true ...}` and `{:ok false ...}` are truthy in Clojure!** Never write `(when (apply-move s m) ...)`. Always destructure `:ok` explicitly or check `(err/ok? res)`.
  2. **Interaction with `next.jdbc/with-transaction`:** Returning `{:ok false ...}` normally from a transaction block does **not** roll back earlier SQL writes in that transaction! Either validate pure engine logic *before* issuing writes, or explicitly mark rollback on domain failure.
  3. **Interaction with Malli instrumentation:** If a public function promises to return `{:ok false :error ...}` on malformed input, do **not** attach default Malli `:input` instrumentation that demands an already-valid `Move` — instrumentation will throw `:malli.core/invalid-input` before your function can return its documented error map! Separate the stages clearly:
     ```text
     External input
       -> decode & validate shape (accepts :any, returns {:ok false ...} on bad shape)
       -> check domain legality (accepts structurally valid Move, returns {:ok false ...} if illegal)
       -> trusted internal transition (narrow precondition; bugs here throw ex-info)
       -> validate resulting invariants (dev/test assertions)
     ```

### Category B: Unexpected Bugs & Infrastructure Failures -> **Exceptions (`ex-info`)**
Examples: broken internal invariant, NPE/`TypeError`, SQLite I/O error or exhausted `SQLITE_BUSY`, network timeout calling an LLM API.
- Throw `ex-info` (`ex-info`, `ex-message`, `ex-data`, and `ex-cause` are portable across both `clojure.core` and `cljs.core`):
  ```clojure
  (throw (ex-info "Internal invariant violated"
                  {:type :katak.engine/invariant-violation}))
  ```
- When catching unexpected exceptions at top-level `.cljc` boundaries, use a reader conditional:
  ```clojure
  (try
    ...
    (catch #?(:clj Exception :cljs :default) e
      ...))
  ```
  *(On JVM, catch `Exception` rather than `Throwable` in normal app code so fatal JVM `Error`s like `OutOfMemoryError` are not silently swallowed; on CLJS, `:default` catches both `js/Error` and non-Error thrown values.)*

### How the Running Server Logs Errors & Stays Healthy
- **Expected domain failures** (`{:ok false :error ...}`) are handled directly in route handlers, mapped by `:category` to `400`/`401`/`403`/`404`/`409`, and logged at `DEBUG`/`INFO` (never `ERROR`).
- **Unexpected exceptions** bubble to a single outermost HTTP exception middleware (and an equivalent top-level `try/catch Exception` wrapper around each background worker iteration such as email outbox delivery):
  - Attaches a `request-id` / correlation ID.
  - Logs **sanitized, allowlisted** structured error metadata + stack trace at `ERROR` level — **never** dumping raw `ex-data` wholesale without redacting secrets, auth headers, PII, or giant LLM payloads.
  - Returns `500 {:error {:type :server/internal :request-id "..."}}` without leaking internals.
  - Leaves the JVM server healthy for all concurrent and subsequent requests.

---

## 6.3 `"Concurrency? (must be upstream of CLJC interface?)"` (Open Question)

**Yes — concurrency belongs strictly upstream (outside) of the CLJC engine and notation interfaces.**

- **Why:** JS is single-threaded (event loop + Promises + optional Web Workers); JVM is multi-threaded (OS threads + JDK 25 virtual threads, blocking I/O). Introducing async constructs (`core.async`, Promises) inside a synchronous turn-based engine adds viral complexity across CLJ/CLJS and undermines simple property testing.
- **Where concurrency lives instead:**
  - **CLJC (`engine`, `notation`)**: Pure, synchronous, immutable values. Immutability makes values safe to share across JVM threads automatically.
  - **Correspondence Server (CLJ)**: Concurrency is handled at the HTTP + SQLite layer — concurrent reads on a read-only WAL pool, serialized writes via a single-connection write pool using Xerial `IMMEDIATE` transactions plus optimistic version checks (`:expected-version`) and idempotency keys (`:request-id`).
  - **Benchmark Runner (CLJ)**: Concurrent LLM API matches run cleanly on JDK 25 **virtual threads** (`Executors/newVirtualThreadPerTaskExecutor`) with straightforward blocking HTTP clients, plus bounded semaphores for per-provider rate limits.
  - **Browser Web App (CLJS)**: Move validation and Replicant rendering stay synchronous on the main thread; HTTP calls happen in async effect handlers. If a computationally heavy client-side bot is ever added, run the unmodified CLJC engine inside a **Web Worker**.

---

## 6.4 `"Interaction with advanced optimized cljs builds"` (Open Question)

Google Closure Compiler's `:advanced` mode performs aggressive dead-code elimination (DCE), inlining, and **JS property-name munging** (`obj.myProp` -> `obj.a`).

**Why Katak's CLJC core is well-positioned:** Pure ClojureScript working on Clojure maps, vectors, sets, and keywords accesses keys through ClojureScript's runtime rather than JS dot-properties, so pure game logic rarely breaks under `:advanced`.

**Real pitfalls to avoid:**
1. **JS interop without externs**: Accessing JS properties like `(.-foo js-obj)` on browser/npm objects without externs gets munged in `:advanced`. Keep JS interop completely out of CLJC modules; in `apps/web`, enable `:infer-externs :auto`, check `*warn-on-infer*` (the CLJS equivalent of JVM's `*warn-on-reflection*`), and annotate `^js` where needed.
2. **`clj->js` keyword-namespace collapse**: Default `clj->js` converts `:engine/version` and `:notation/version` both to `"version"`, silently dropping keys! Use Transit/EDN for CLJS↔CLJ communication or explicit key serializers when talking to JS APIs.
3. **Malli in `:advanced` builds**:
   - Keep `malli.dev`, `malli.instrument`, `malli.generator`, and `clojure.test.check` strictly out of production CLJS namespaces.
   - Avoid string-evaluated `malli.sci` schemas (`[:fn "(fn [x] ...)"]`).
   - Note that simply passing a reduced registry to `m/validator` does *not* by itself prove Closure eliminates Malli's default registry initialization — if production JS bundle size becomes material, measure the compiled bundle and inspect `malli.registry/type "custom"` (`:closure-defines`).
4. **Verify `:advanced` early in CI**: Run `shadow-cljs release node-test` (which uses `:advanced` by default) in CI for the engine/notation, and add browser release smoke tests once `apps/web` exists.

---

## 6.5 `"I need to learn more about :local/root"`

`:local/root` is a `deps.edn` coordinate type pointing directly to another directory on disk that has its own `deps.edn`, letting one project depend on another's source paths and dependencies without building/installing JARs.

```edn
;; [Illustrative] apps/server/deps.edn
{:paths ["src" "resources"]
 :deps {org.clojure/clojure {:mvn/version "1.12.8"}
        katak/engine        {:local/root "../../modules/engine"}
        katak/notation      {:local/root "../../modules/notation"}}}
```

**The 6 core rules of `:local/root` (`[Verified]` against `tools.deps 0.33.1655`):**
1. **Relative paths resolve relative to the declaring `deps.edn` file**, not your current shell working directory. Always use relative paths (`"../../modules/engine"`), never absolute paths.
2. **Transitive deps & paths merge automatically**: If `server` depends on `notation`, and `notation` depends on `engine` + `malli`, `server` receives `engine`'s `:paths` and `malli` transitively.
3. **Aliases in `:local/root` dependencies are NEVER inherited**: `tools.deps` reads only top-level `:paths` and `:deps` from a `:local/root` project — never its `:aliases` (like `:test` or `:dev`). This is why a root umbrella must list sub-module test directories explicitly.
4. **IMPORTANT — `tools.deps` does NOT reject cyclic `:local/root` declarations!** Verified empirically on this repo's `tools.deps 0.33.1655`: `A -> B -> A` resolves cleanly (`:new-top-dep`, `:new-dep`, `:use-top`) and puts both on the classpath. If you require an acyclic module DAG, check the declared `:local/root` graph explicitly (don't rely on `tools.deps` to reject cycles).
5. **Top-level declarations override transitive versions (even downward!)**: `tools.deps` picks top-level coordinates first, then newest Maven version across equal-depth conflicts. Real example in this repo: `metosin/malli 0.20.4` brings in `org.clojure/test.check 1.1.3` transitively — declaring `org.clojure/test.check 1.1.1` at the top level actually **downgrades** it.
6. **Three distinct dependency graphs exist**: (a) declared `deps.edn` module graph, (b) actual namespace `require` graph, and (c) resolved runtime classpath. Each answers a different question; no single tool checks all three.

---

## 6.6 `"What is 'build.clj'?"`

`build.clj` is the conventional script name for **`clojure.tools.build`**, Clojure's official build library (replacing declarative Leiningen `project.clj` files with ordinary Clojure functions):
- Configured as a tool alias in root `deps.edn`:
  ```edn
  ;; [Illustrative]
  :aliases
  {:build
   {:deps {io.github.clojure/tools.build {:mvn/version "0.10.6"}}
    :ns-default build}}
  ```
- Invoked with `clojure -Srepro -T:build uber :app :server`.
- **How `-T` works**: `-T` replaces your project `:paths` with `["."]` and drops your project `:deps`, running `build.clj` with only the `:build` alias's dependencies (and `.` so `build.clj` is loadable) — preventing your app dependencies from interfering with build tooling.
- Inside `build.clj`, you call `clojure.tools.build.api` (`b/create-basis`, `b/copy-dir`, `b/compile-clj`, `b/uber`, `b/jar`, `b/delete`).
- **Prerequisite for executable uberjars**: Your entry-point namespace (e.g., `katak.server.main`) must include `(:gen-class)` in its `ns` form and define a `-main` function so `java -jar ...` can invoke it.

---

## 6.7 `"Keep one root build.clj parameterized by app ... binding b/*project-root*"` (Investigate This)

**How it works:** Rather than duplicating `build.clj` in every `apps/*` directory, you keep one `build.clj` at the repository root and use `b/with-project-root` (which binds `clojure.tools.build.api/*project-root*`) to target the selected app directory:

```clojure
;; [Illustrative] build.clj at repo root
(ns build
  (:require [clojure.tools.build.api :as b]))

(def apps
  {:server {:dir      "apps/server"
            :main     'katak.server.main
            :jar      "katak-server.jar"
            :manifest {"Enable-Native-Access" "ALL-UNNAMED"}}
   :cli    {:dir  "apps/cli"
            :main 'katak.cli.main
            :jar  "katak-cli.jar"}})

(defn uber [{:keys [app] :or {app :server}}]
  (let [{:keys [dir main jar manifest]}
        (or (get apps app)
            (throw (ex-info "Unknown app" {:app app :known (keys apps)})))]
    (b/with-project-root dir
      (let [class-dir "target/classes"
            uber-file (str "target/" jar)
            basis     (b/create-basis {:project "deps.edn"})]
        (b/delete {:path "target"})
        (b/copy-dir {:src-dirs   ["src" "resources"]
                     :target-dir class-dir})
        (b/compile-clj {:basis      basis
                        :ns-compile [main]
                        :class-dir  class-dir})
        (b/uber {:class-dir class-dir
                 :uber-file uber-file
                 :basis     basis
                 :main      main
                 :manifest  (or manifest {})})))))
```

**Key nuances (`[Verified]` against `tools.build v0.10.6` and [devenv.nix](../../devenv.nix)):**
1. **`b/create-basis` already defaults to `:user nil`**: Unlike raw `clojure.tools.deps/create-basis`, `clojure.tools.build.api/create-basis` in `0.10.6` merges `:user nil` by default, so `~/.clojure/deps.edn` is ignored automatically (passing `:user nil` explicitly is harmless).
2. **`b/with-project-root` scopes relative paths**: Inside `(b/with-project-root "apps/server" ...)`, `"deps.edn"` reads `apps/server/deps.edn` (resolving its `:local/root` coordinates relative to `apps/server/`), and `"target/katak-server.jar"` writes to `apps/server/target/katak-server.jar`, avoiding collisions across apps.
3. **Compilation & uberjar packaging**: `:ns-compile [main]` AOT-compiles `main` and its transitive requires (including `:local/root` modules), while `b/uber` bundles `:paths` from all `:local/root` libs in `basis`. Still, always run an **actual packaged artifact smoke test** (`katak-run apps/server/target/katak-server.jar --healthcheck` or similar) to catch resource collisions, dynamically loaded namespaces, `META-INF/services` descriptors, or native library loading issues!
4. **JDK 25 native access note**: [devenv.nix](../../devenv.nix#L48) already passes `--enable-native-access=ALL-UNNAMED` inside `katak-run`, so setting `"Enable-Native-Access" "ALL-UNNAMED"` in the uberjar `:manifest` is redundant when launched via `katak-run`, though helpful if someone invokes `java -jar katak-server.jar` directly.

---

## 6.8 `"Respect -Srepro in every standalone module ... org.clojure/clojure, :test alias, bb check-deps, bb test:isolated"` (Investigate This)

1. **What `-Srepro` actually strips**: Clojure CLI merges up to 4 config layers: (1) install-level `deps.edn`, (2) user `~/.clojure/deps.edn`, (3) project `./deps.edn`, (4) `-Sdeps`. `-Srepro` ignores **#2 (`~/.clojure/deps.edn`)**. Install-level `deps.edn` still supplies a fallback Clojure version, which can differ across machines — so explicitly declaring `org.clojure/clojure {:mvn/version "1.12.8"}` in every standalone module pins the exact runtime version everywhere.
2. **Keep `:test` minimal and separate from runner `:main-opts`**:
   Each standalone module only needs `:aliases {:test {:extra-paths ["test"] :extra-deps {...module-test-deps...}}}`. A Babashka `bb test:isolated` task can inject the test runner via `-Sdeps` (or a shared runner command) rather than duplicating test-runner git SHAs into every module's `deps.edn`.
3. **What `bb test:isolated` proves — and what it does NOT prove**:
   - **Proves**: The exercised tests in module M pass using only module M's `deps.edn` + `:test` classpath, without other modules preloaded.
   - **Does NOT prove**:
     - That *production* code in M didn't accidentally require a `:test`-only dependency.
     - That a dependency wasn't obtained *transitively* without being declared directly.
     - That untested namespaces in M even compile/load.
     - That a packaged uberjar contains all required resources/native libs.
   - Once you have distinct deployable apps (Stage 3+), pair **isolated tests** with a **production-classpath namespace load check** and a **packaged artifact smoke test**.
4. **What `bb check-deps` should check (once you have >= 2 `deps.edn` files)**:
   - Normalize `:local/root` paths and verify the declared module graph is **acyclic** (since `tools.deps` won't catch cycles!).
   - Verify shared library coordinates don't silently drift across runtime modules (while cleanly separating independent tool aliases like `:mcp` or `:build` and allowing documented intentional overrides).
   - Verify every module is represented in the root umbrella `deps.edn` (both `:deps` and `:aliases :test :extra-paths`).

---

## 6.9 `"Keep a root umbrella deps.edn for dev, LSP, and katak-nrepl"` (Investigate This)

The root `deps.edn` acts as the developer/agent workstation classpath — not a deployable artifact (`[Illustrative]`):

```edn
;; /deps.edn (root umbrella — illustrative Stage 3 layout)
{:paths []
 :deps
 {org.clojure/clojure {:mvn/version "1.12.8"}
  katak/engine        {:local/root "modules/engine"}
  katak/notation      {:local/root "modules/notation"}}

 :aliases
 {:dev
  {:extra-paths ["dev"]}

  :test
  {:extra-paths ["modules/engine/test"
                 "modules/notation/test"]
   :extra-deps  {org.clojure/test.check {:mvn/version "1.1.3"}}}

  :test-clj
  {:extra-deps {io.github.cognitect-labs/test-runner
                {:git/tag "v0.5.1" :git/sha "dfb30dd"}}
   :main-opts  ["-m" "cognitect.test-runner"
                "-d" "modules/engine/test"
                "-d" "modules/notation/test"]}

  :cljs
  {:extra-deps {thheller/shadow-cljs {:mvn/version "3.5.0"}}}

  :nrepl
  {:extra-deps {nrepl/nrepl {:mvn/version "1.8.0"}}
   :main-opts  ["-m" "nrepl.cmdline" "--bind" "127.0.0.1" "--port" "0"]}

  :mcp
  {:extra-deps
   {io.github.bhauman/clojure-mcp
    {:git/tag "v0.7.0"
     :git/sha "bbb0a9f37fd5423d62a66d0b7efaf724993a4e64"}}
   :exec-fn clojure-mcp.main/start}

  :build
  {:deps       {io.github.clojure/tools.build {:mvn/version "0.10.6"}}
   :ns-default build}}}
```

**CRITICAL test-runner gotcha (`[Verified]` against `cognitect-labs/test-runner v0.5.1`):**
- Cognitect's test runner defaults to scanning `-d test` only! Putting `"modules/engine/test"` on `:extra-paths` does **not** make Cognitect discover tests there unless you pass `-d modules/engine/test ...` explicitly.
- Even worse, Cognitect's runner **exits with code `0` when zero tests run** (`failures == 0 && errors == 0`)! In an agentic workflow, always verify **nonzero test counts** (and test with a deliberate failing fixture once when setting up your runner) so a misconfigured `-d` path never gives a false green build.
- Also notice `:test` (paths + test deps) is split from `:test-clj` (JVM runner) and `:cljs` (`shadow-cljs`), so `-M:test:cljs` composes cleanly without pulling JVM runner `:main-opts`.

---

## 6.10 `"Malli fits a :local/root monorepo unusually well ... pure registry map and compose upward along the DAG"` (Investigate This)

**Why avoid `mr/set-default-registry!`:**
`mr/set-default-registry!` mutates a single global registry. In a modular monorepo, load order becomes hidden state: tests can pass in the umbrella only because another module mutated the global registry first, and then fail in isolation or behave unpredictably under `shadow-cljs` hot reloads.

**Pure DAG registry composition (`[Verified]` against pinned `metosin/malli 0.20.4`):**
```clojure
;; modules/engine/src/katak/engine/schema.cljc
(ns katak.engine.schema
  (:require [malli.core :as m]
            [malli.registry :as mr]))

(def schemas
  {:katak.engine/player [:enum :white :black]
   ;; Using :vector with :min/:max instead of :tuple ensures faithful JSON Schema
   ;; (emits minItems & maxItems; :tuple emits prefixItems which allows shorter arrays)
   :katak.engine/coord  [:vector {:min 2 :max 2} [:int {:min 0 :max 7}]]
   :katak.engine/move   [:map {:closed true}
                         [:from :katak.engine/coord]
                         [:to   :katak.engine/coord]]
   :katak.engine/error  [:map {:closed true}
                         [:category :keyword]
                         [:type     :keyword]
                         [:message  :string]
                         [:data     {:optional true} :map]]})

(defn result-schema [value-schema]
  [:or
   [:map {:closed true} [:ok [:= true]]  [:value value-schema]]
   [:map {:closed true} [:ok [:= false]] [:error :katak.engine/error]]])

(def registry
  (mr/composite-registry
    (m/default-schemas)
    (mr/fast-registry schemas)))

;; Pre-compile validators at load time (note: re-eval when reloading in nREPL!)
(def valid-move?  (m/validator :katak.engine/move {:registry registry}))
(def explain-move (m/explainer :katak.engine/move {:registry registry}))
```

Downstream modules merge upstream pure schema maps safely (using `merge-with` to fail fast if two modules ever collide on a schema key):
```clojure
;; [Illustrative]
(defn merge-schemas [& maps]
  (apply merge-with
         (fn [_ _] (throw (ex-info "Duplicate Malli schema key across modules" {})))
         maps))
```

**Important Malli subtleties (`[Verified]` against `0.20.4`):**
1. **Closed envelopes**: Use `{:closed true}` on result/wire maps so `{:ok true :value x :error y}` is rejected.
2. **JSON decoding**: Default `mt/json-transformer` does **not** keywordize JSON string map keys — pass `(mt/json-transformer {::mt/keywordize-map-keys true})`, and remember that **decoding does not validate** (always validate after decoding).
3. **JSON Schema for LLM structured outputs**: `malli.json-schema/transform` on `[:tuple ...]` omits `minItems` (allowing shorter arrays in JSON Schema), and Malli maps are open by default whereas OpenAI strict structured outputs require `additionalProperties: false` (`{:closed true}`). Always test generated JSON Schemas against target LLM provider requirements.
4. **nREPL reload subtlety**: Because `(def valid-move? (m/validator ...))` captures compiled schema functions at load time, editing `schemas` and running `(require 'katak.engine.schema :reload)` updates `valid-move?` in *this* namespace, **but** any downstream namespace holding a precompiled validator built from the old `engine/schemas` map will keep using the stale validator until that downstream namespace is also reloaded!

---

## 6.11 Problems Noted: `"Unified vs isolated REPL?"`, `"Dependency version drift?"`, & `"Dependency"`

- **Unified vs. isolated REPL**: Keep the single-owner root `katak-nrepl` workflow documented in [AGENTS.md](../../AGENTS.md) for daily human and `clojure-mcp` work. Do not juggle multiple nREPL servers per module; instead rely on fresh-process verification (`clj-kondo`, tests, and later isolated module tests) to catch umbrella leaks. Remember both reload hazards: deleted vars and stale precompiled validators/facade `def`s.
- **Dependency version drift**: Don't build `bb check-deps` while you only have one `deps.edn`. Add it once you have >= 2 module `deps.edn` files, normalizing `:local/root` paths and separating independent tooling aliases (`:mcp`, `:build`) from runtime modules.
- **Truncated `"Dependency"` bullet**: See §3.10 — track the three distinct graphs (declared `:local/root` DAG, namespace requires, and resolved classpath including transitive leaks and top-level version overrides like `test.check 1.1.3` vs. `1.1.1`).

---

## 6.12 `"What do I do about shared utility code?"` (Open Question)

Avoid creating a generic `modules/common` or `modules/utils` dumping ground — once created, everything depends on it and it becomes an unmaintainable coupling magnet. Use a 3-tier rule:
1. **Tiny generic helpers (5–15 lines, e.g., `map-vals`)**: Duplicate privately inside the 1–2 modules that need them. Small duplication beats cross-module coupling.
2. **Domain concepts (coordinates, board helpers, move predicates)**: Belong in the **domain module that owns the concept** (`modules/engine`), never in a utils module.
3. **Genuine cross-cutting contract vocabulary** (e.g., standard `{:ok ...}`/`{:error ...}` helpers and `merge-schemas`): Only if shared across 3+ modules, create a tiny, narrowly named leaf module (e.g., `modules/result`) with an explicit one-sentence scope and zero domain logic.

---

## 6.13 `"Compare clj-depend with clj-kondo more meaningfully"` (Investigate This)

Both tools run inside `clojure-lsp` and in CI, **and `clj-kondo` can already enforce module interface boundaries cleanly on Day 1 without custom hooks!**

| Dimension | `clj-kondo` (already pinned in `devenv.nix` `build` & `dev`) | `clj-depend` (not yet provisioned in `devenv.nix` `build`) |
| :--- | :--- | :--- |
| **Core strength** | Fast static linting (syntax, arity, unused vars, CLJ+CLJS `.cljc` branch analysis) **plus** namespace-scoped `:config-in-ns` + `:ns-groups` + `:discouraged-namespace` / `:discouraged-var`. | Dedicated macro-architecture layer model (`:layers`, `:accesses-layers`, `:accessed-by-layers`, `:rules`), cycle analysis, and native `clojure-lsp` diagnostics. |
| **Can enforce interface-only boundaries?** | **Yes (`[Verified]` on repo's `clj-kondo 2026.12.01`)** — blocks external requires of internal namespaces, including inside `#?(:cljs ...)` branches of `.cljc` files, with zero custom hooks! | **Yes** — expresses multi-layer DAG policies concisely once you have many layers/modules. |
| **Provisioning cost today** | Zero — already installed in `dev` and `build` profiles. | Requires adding `clj-depend` (or `clojure-lsp` CLI) to the `build` profile / CI alias. |
| **What NEITHER catches** | Dynamic `requiring-resolve`, macro-emitted requires, undeclared Maven deps, or **data-shape coupling** like `(get-in state [:board ...])`. | Same limitations. |

**Working `clj-kondo` interface enforcement (`[Verified]` on pinned `clj-kondo 2026.12.01`):**
```edn
;; .clj-kondo/config.edn
{:ns-groups
 [{:name    engine-private
   :pattern "^katak[.]engine[.](?!interface$).+"}
  {:name    engine-external
   :pattern "^(?!katak[.]engine[.]).+"}]

 :config-in-ns
 {engine-external
  {:linters
   {:discouraged-namespace
    {engine-private
     {:level   :error
      :message "Require katak.engine.interface instead of engine internals"}}}}

  ;; Bonus guardrails directly aligned with architecture.md:
  katak.engine
  {:linters
   {:discouraged-var
    {malli.registry/set-default-registry!
     {:level :error :message "Compose pure Malli registries instead of mutating the global default"}
     clojure.core/rand
     {:level :error :message "Keep katak.engine deterministic; inject PRNG/seed from callers"}}}}}
```

**When to add `clj-depend` later (Stage 3+):** If the number of modules and inter-layer rules grows large enough that maintaining `:ns-groups` regexes in `clj-kondo` becomes verbose, add `.clj-depend/config.edn` (using **valid EDN regex strings**, *not* Clojure `#"..."` literals, covering all declared `:source-paths` and test paths as needed):
```edn
;; [Illustrative] .clj-depend/config.edn (valid EDN strings, not #"..." literals!)
{:source-paths #{"modules/engine/src"
                 "modules/notation/src"}
 :layers
 {:engine-interface   {:defined-by         "^katak\\.engine\\.interface$"
                       :accesses-layers    #{:engine-impl}}
  :engine-impl        {:defined-by         "^katak\\.engine\\.(?!interface$).*"
                       :accessed-by-layers #{:engine-interface :engine-impl}
                       :accesses-layers    #{:engine-impl}}
  :notation-interface {:defined-by         "^katak\\.notation\\.interface$"
                       :accesses-layers    #{:notation-impl :engine-interface}}
  :notation-impl      {:defined-by         "^katak\\.notation\\.(?!interface$).*"
                       :accessed-by-layers #{:notation-interface :notation-impl}
                       :accesses-layers    #{:notation-impl :engine-interface}}}}
```

**Recommendation:** Start with `clj-kondo` on Day 1 (zero extra setup, already in `devenv.nix`, verified on `.cljc`). Add `clj-depend` later only when the layer graph becomes complex enough to warrant it. Always include a deliberate violation fixture when configuring either tool so you know the linter actually fails on bad requires.

---

## 6.14 `"Refresh on property tests & behavior tests"` (Outer-Loop Agentic Verification)

In an 80:20 LLM:Human workflow, **independent fixtures + interface-level behavior tests + well-designed property tests** are your primary control surface.

### 1. Human-Adjudicated Fixtures (First Line of Semantic Defense)
Property tests alone cannot detect a shared misinterpretation of Katak's rules (e.g., omitting a whole class of legal moves). Start with a small, human-verified corpus of concrete positions with:
- Complete expected legal-move sets.
- Tricky rules edge cases and expected outcomes.
- Known game-tree node counts from starting/midgame positions.

### 2. Property-Based Tests (`clojure.test.check` + Reachable-State Generators)
Instead of hardcoding single inputs, assert universal invariants over generated reachable positions and let `test.check` shrink failures to minimal counterexamples. High-value Katak properties (adapt to your final rules spec — do not assume rules like alternating turns or piece conservation unless Katak actually has them):
- **Notation round-trip**: `parse(format(state)) == {:ok true :value state}` and `parse-game(format-game(transcript)) == {:ok true :value transcript}` (plus explicit decision on whether non-canonical input parses cleanly).
- **Legal-move soundness**: Every move in `(legal-moves state)` succeeds when passed to `(apply-move state move)` and yields a valid `State` satisfying game invariants.
- **Illegal-move rejection**: Any structurally valid move not in `(legal-moves state)` returns `{:ok false :error ...}` without throwing.
- **Determinism**: Replaying the same concrete move sequence produces identical canonical states.
- **Engine terminal-state invariant**: Once the *engine* marks a position rules-terminal, `(legal-moves state)` is empty, `(outcome state)` is present, and further `apply-move` calls return a domain error *(distinct from administrative match termination like resignation/timeout!)*.
- **CLJ-vs-CLJS corpus equivalence**: Generate a concrete move-sequence corpus once and replay it identically on both JVM and Node, asserting canonical state equality at every ply.
- **Stateful DB/server model testing**: Run random command sequences (`create-game`, `submit-move`, retries with same `:request-id`, stale `:expected-version`, concurrent submissions) against a **file-backed temporary SQLite DB** with separate connections and compare against a simple pure reference model.

*Tip for generators*: Don't rely solely on random `malli.generator` board maps — random boards are usually unreachable/illegal. Build a **reachable-state generator** that starts from `(initial-state)` and plays random legal moves for `0..N` plies!

### 3. Behavior Tests Over Public Interfaces
Test observable behavior through `katak.<mod>.interface` rather than mocking internal helpers (`katak.<mod>.impl.*`). That lets coding agents refactor internal data structures or algorithms freely without breaking brittle mocks, while keeping behavioral regressions loud.

---

# Appendix: Peer Review Summary (`gpt-6.3-astra`, Max Thinking)

An independent peer review of the initial draft was conducted using `gpt-6.3-astra` at `--effort max` (`--sandbox read-only`), which verified claims against upstream sources and ran targeted experiments on this repository's pinned `tools.deps 0.33.1655`, `Malli 0.20.4`, `clj-kondo 2026.12.01`, `tools.build v0.10.6`, `cognitect-labs/test-runner v0.5.1`, and `shadow-cljs 3.5.0`.

### Key Feedback Integrated
- **Critical technical corrections (P0/P1)**:
  - Corrected the false claim that `tools.deps` rejects cyclic `:local/root` graphs (empirically disproved on `0.33.1655`); added the three-graph distinction (declared `deps.edn`, namespace requires, resolved classpath) and replaced our invented version-drift hypothetical with the real `malli 0.20.4` (`test.check 1.1.3`) downgrade example.
  - Caught Cognitect `test-runner`'s silent exit-`0` on zero discovered tests and default `-d test` path; split `:test` / `:test-clj` / `:cljs` aliases, fixed invalid EDN in the umbrella snippet, and clarified that `katak-mcp` runs in a separate JVM from `katak-nrepl`.
  - Caught the conflict between default Malli input instrumentation and `{:ok false :error ...}` contracts; fixed closed result envelopes, `mt/json-transformer {::mt/keywordize-map-keys true}`, `[:vector {:min 2 :max 2} ...]` vs. `:tuple` JSON Schema behavior, and nREPL stale compiled-validator caveats.
  - Corrected `tools.build v0.10.6`'s `b/create-basis` default (`:user nil` is already the default), added the `(:gen-class)` + `-main` uberjar prerequisite, and noted `devenv.nix`'s `katak-run` already passes `--enable-native-access=ALL-UNNAMED`.
  - Upgraded the `clj-kondo` vs. `clj-depend` comparison with a live-verified `clj-kondo 2026.12.01` `:ns-groups` + `:config-in-ns` config (working on `.cljc` branches without custom hooks!), fixed invalid regex literals in the `clj-depend` EDN example, and recommended starting with `clj-kondo`.
  - Corrected `shadow-cljs` details (`*warn-on-infer*`, single `:node-test` target supporting both `compile` and `release`, `clj->js` keyword-namespace collapse).
- **High-impact architectural & domain additions**:
  - Elevated **shared data representation vs. module encapsulation** as the central architectural tension and key missing design question.
  - Added the **80:20 correlated-error problem** and **human-adjudicated fixture corpus** as an independent source of correctness.
  - Separated **engine rules** from **match administration**, added **SQLite/`next.jdbc`/Xerial transaction & rollback pitfalls**, **command idempotency**, **benchmark experimental validity** (seat swaps, Bradley–Terry divergence, auditability vs. hosted-LLM reproducibility), **subprocess hardening beyond `ProcessBuilder`**, and **sanitized logging** (never dumping raw `ex-data`).
  - Reversed the phasing to validate a **CLJC rules + notation slice on both JVM and Node first** before building multi-module workspace automation.
  - Removed unsupported numeric estimates (`60%`, `10–100x`, `95%`) and replaced over-broad guarantees with explicit statements of what each check verifies; tagged snippets as `[Verified]` vs. `[Illustrative]`.

### Feedback Deliberately Adapted / Declined
- **Keeping tooling reference explanations inside this document**: Astra suggested splitting the tooling tutorials into separate reference notes to keep this file shorter for agent context. Because you explicitly asked for a single comprehensive assessment containing full explanations of every `"investigate this"` and open question, I kept them together here, cleanly partitioned into **Part I (Architectural Assessment)** and **Part II (Reference Explanations)** — you can still extract Part II later if you want a slim permanent prompt file.
