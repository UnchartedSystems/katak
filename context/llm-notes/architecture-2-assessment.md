# `Architecture-2.md` Assessment

Date: 2026-12-31
Target: [architecture-2.md](file:///Users/dan/projects/katak/context/notes/architecture-2.md)
Context Reviewed: [vision.md](file:///Users/dan/projects/katak/context/notes/vision.md), [db-fixes.md](file:///Users/dan/projects/katak/context/notes/db-fixes.md), [architecture.md (archived)](file:///Users/dan/projects/katak/context/archive/architecture.md), [deps.edn](file:///Users/dan/projects/katak/deps.edn), [devenv.nix](file:///Users/dan/projects/katak/devenv.nix), [AGENTS.md](file:///Users/dan/projects/katak/AGENTS.md), [readme.md](file:///Users/dan/projects/katak/readme.md)
Peer Review: Adversarially reviewed via Codex (`gpt-6.3-astra`), including live checks against the local toolchain (Clojure `1.12.8`, Clojure CLI `1.12.8.1686`, Malli `0.20.4`, JDK `25`, `clj-kondo`, `sqlite3`) and upstream sources; verified technical corrections and refinements have been integrated below.

---

## Executive Summary & Baseline Facts

`Architecture-2.md` lays out a strong, pragmatic foundation for an agent-heavy Clojure/ClojureScript project: explicit module boundaries, a pure `.cljc` game engine, structured domain errors, layered verification, and low-ceremony infrastructure.

### Current Repository Baseline (Facts vs. Proposed Future Setup)
To avoid confusing existing setup with future recommendations, here is what exists in the repository today:
- **Pinned today:** JDK 25 (`devenv.nix`), Clojure CLI `1.12.8.1686`, Clojure runtime `1.12.8`, Malli `0.20.4` (`deps.edn`; brings `org.clojure/test.check 1.1.3` transitively), `clj-kondo`, `clojure-lsp`, `babashka`, `sqlite3`, `nodejs` + `pnpm` (in opt-in `web` profile), and `katak-nrepl` / `katak-mcp` (`devenv.nix` + `AGENTS.md`).
- **Not configured yet:** Application source files, an automated test runner (the `:test` alias currently only adds `"test"` to `:extra-paths`), `bb` task scripts, `:bench` aliases, `shadow-cljs`, ClojureScript, Replicant, `sqlite-jdbc` / `next.jdbc` / HikariCP, a logging implementation, or uberjar packaging (`build.clj`). All commands referencing those below are **proposed future commands**.
- **Existing layout drift:** `deps.edn` currently lists `:paths ["src/shared" "src/server" "src/client" "resources"]`, while `readme.md` and `context/archive/architecture.md` explore a `:local/root` modular monorepo, and `architecture-2.md` introduces `katak.<module>.interface` / `katak.<module>.impl.*`.

### High-Level Decision Scorecard

| Section in `Architecture-2.md` | Verdict | Primary Feedback |
|---|---|---|
| 1. File Structure (`interface` / `impl`) | **Adopt with refinements** | Strong convention for humans and LLMs. Enforce mechanically (test `clj-kondo` vs. `clj-depend` on concrete rules) and reconcile `deps.edn` with the `:local/root` vs. namespace-only decision. |
| 2. Exception Handling | **Revise mechanism; keep separation** | Separating domain errors from unexpected bugs is strong, but return domain errors as data directly by default (reserving narrowly tagged internal exceptions for real cases like deep parser bailout or DB rollback). Add an explicit **operational failure** category, define unit-of-work boundaries, and make success vs. error schemas disjoint. |
| 2a. Logging & CLJS Client Errors | **Open — explained below** | Use structured stdout logs (`Telemere` + single SLF4J provider, or SLF4J/Logback), keep error-digest state out of the main app SQLite DB, and treat future browser error reports as untrusted, rate-limited, redacted input. |
| 2b. Safeguarding Secrets | **Open — explained below** | Defense in depth: exclude secrets at collection time, use allowlisted diagnostic builders (route templates, not raw `:uri`), configure serializer/logger redaction, add non-printing wrappers only as a backstop, and test with canary credentials. |
| 3. CLJC Considerations | **Open — explained below** | Focus on the concrete divergences that bite engines/parsers (1-char strings vs. chars, numbers/ratios/53-bit ints/32-bit bitwise ops, `subs`, regexes, unordered maps/sets, non-cryptographic CLJS `random-uuid`) and run Node parity tests in Phase 1. |
| 4. CLJS–CLJ Boundary (EDN) | **Adopt with caveats** | Clarify plain EDN vs. Cognitect Transit. Plain EDN is a fine default for small web payloads if parsed safely (`clojure.edn/read-string` + trailing-form, size, depth, and reader-tag guards). Keep serialization decoupled from external/LLM agent APIs. |
| 5. Transitive Dependencies | **Revise** | Inspect transitive trees (`clojure -Srepro -Stree`) periodically, but do **not** declare all transitive deps in `deps.edn` (in `tools.deps`, top-level pins override newer transitive versions and cause stale lock-ins). Declare direct & runtime deps; override transitives only for real conflicts/vulnerabilities. |
| 6. Verification Stack | **Adopt with corrections** | Major catches: (1) `*warn-on-boxed-math*` does not exist—`*unchecked-math* :warn-on-boxed` **disables overflow checks**, so do not leave it on by default; (2) `shadow-cljs` `:node-test` *does* support `release` (`:advanced`) directly; (3) `malli.dev/start!` prints rather than throws by default, and `m/coercer` throws by default; (4) elevate persistent context governance and benchmark integrity. |
| 7. SQLite | **Open — explained below** | Pure core + short `BEGIN IMMEDIATE` write tx fits well, **but** returning `{:error ...}` from `next.jdbc/with-transaction` commits prior writes—must validate before writing or roll back explicitly. Favor `synchronous=FULL` initially for correspondence play, verify `sqlite_version()` inside `sqlite-jdbc`, and start simple for local CLI/benchmarks before adding split HikariCP pools. |

---

## Detailed Section-by-Section Assessment

The sections below follow the exact order of [architecture-2.md](file:///Users/dan/projects/katak/context/notes/architecture-2.md), giving each decision or open question one authoritative analysis.

---

### 1. File Structure (`katak.<module>.interface` and `katak.<module>.impl.*`)

**Decision vetted:** Use `katak.<module>.interface` as the public entry point and `katak.<module>.impl.*` for internal module namespaces, to guide LLMs and simplify `clj-kondo` or `clj-depend` enforcement.

**Verdict: Adopt with refinements.**

#### What works well
- **Unambiguous signal for LLMs and humans:** An explicit `interface` entry point and `impl` namespace segment make public vs. private boundaries obvious in `:require` lists, grep results, and stack traces. It captures the clearest benefit of Polylith's interface convention without adopting Polylith's workspace tooling.
- **Clean contract surface:** Placing public docstrings and key Malli schemas on `katak.<module>.interface` creates one readable entry point per module for coding agents and behavioral tests.
- **Machine-enforceable:** Having a consistent `.impl.` segment makes static dependency rules straightforward to write and audit.

#### Feedback & open ambiguities to resolve
1. **Separate two different architectural mechanisms: namespace rules vs. `:local/root` classpath isolation.**
   - **Namespace rules** (`clj-kondo` / `clj-depend`) control *which namespaces may require which interfaces*.
   - **`:local/root` modules** (`modules/<mod>/deps.edn`, `apps/<app>/deps.edn`) control *which dependencies enter each build/deployment artifact* (ensuring the hosted web server doesn't ship benchmark/CLI dependencies, and supporting Katak's goal in `readme.md` to test `:local/root` modularity).
   - Today, `deps.edn` uses `:paths ["src/shared" "src/server" "src/client" "resources"]`—neither layout is implemented yet. Pick one cleanly before writing production code.
   - **Important `:local/root` caveat:** If you adopt `:local/root` with a root umbrella `deps.edn` (so `katak-nrepl`, `clojure-mcp`, and `clojure-lsp` see the whole repo), remember that **the umbrella REPL can hide undeclared module dependencies**. Whenever a module owns its own `deps.edn`, verify it in a fresh isolated process and inspect the final production artifact's classpath to confirm CLI/benchmark libraries are genuinely excluded.
2. **Use thin `defn` wrappers on `interface`, not bare `def` aliases:** Writing `(def apply-move impl/apply-move)` can drop `:arglists` and weaken static arity/schema checks unless metadata is copied carefully. Thin delegating `defn` wrappers keep `clj-kondo`, `m/=>`, and docstrings clean and explicit.
3. **Define test namespace rules explicitly:** Allow black-box tests (`katak.<module>.interface-test` or `katak.<module>.<feature>-test`) to require only `interface` namespaces. If a module has complex internals that warrant white-box tests, permit `katak.<module>.impl.*-test` to require `katak.<module>.impl.*` *within the same module only*.
4. **Keep `.cljc` module organization clean:** Shared modules (e.g., `katak.engine.interface`, `katak.notation.interface`) should be `.cljc`. Avoid splitting one namespace into parallel `.clj` and `.cljs` files unless platform divergence forces it; isolate tiny platform differences inside one `impl.platform` `.cljc` helper.
5. **Enforce mechanically—don't rely on LLM naming discipline:** Test your chosen enforcement tool (`clj-kondo` or `clj-depend`; see Section 6.4) against a small suite of deliberately allowed and forbidden imports (including inside `#?(:cljs ...)` reader conditionals) to confirm violations actually fail verification.

**When to revisit:** When splitting into multiple deployable apps (e.g., hosted correspondence server vs. local benchmark runner) or if any single `interface` namespace grows unwieldy enough to split into two cohesive modules.

---

### 2. Exception Handling (CLJ, CLJC, CLJS)

**Decision vetted:**
1. Expected invalid inputs/states throw exceptions inside a module, get caught at the module boundary, and are converted into `{:error :engine/invalid-move :description "..." :details {}}`.
2. Open ambiguity: Should `:description` live in the error map, or should a separate `.cljc` file map error keys to descriptions?
3. Unexpected bugs are caught inside a module and rethrown, to be handled and logged at the relevant unit-of-work boundary.

**Verdict: Keep the separation between domain errors and unexpected exceptions; revise the internal throw/rethrow mechanics and add explicit error categories & unit-of-work policies.**

#### A. Vetting the error categories (expand from 2 to 4)
The core idea—returning expected domain outcomes as data while letting unexpected failures bubble to a top-level handler—is strong Clojure design and keeps pure `.cljc` modules free of logging concerns. However, treating every non-domain failure as a single "unexpected bug" bucket blurs distinct failure modes. Define four explicit categories:

| Category | Examples in Katak | Handling |
|---|---|---|
| **1. Expected external/domain error** | Malformed notation string, malformed HTTP payload, structurally valid but illegal move, wrong player's turn, game already finished | Return a structured error map from the module boundary. |
| **2. Internal contract violation** | Internal module passes a string or `nil` where `engine/apply-move` requires a `GameState` | Fail fast via Malli instrumentation (dev/test) or assertion—treat as a programmer bug, not a normal domain error. |
| **3. Operational / infrastructure failure** | LLM API timeout or rate limit, SMTP server down, SQLite unavailable or lock timeout | Catch at the relevant orchestration boundary, classify explicitly (e.g., retryable vs. fatal), and **never** misclassify as a programmer bug or an LLM game loss. |
| **4. Unexpected bug** | `NullPointerException`, broken invariant, unhandled edge case | Let propagate naturally to the top-level unit-of-work boundary; log once with safe context, return a sanitized failure. |

#### B. Vetting "throw internally, catch at module boundary"
- **Prefer returning domain error maps directly inside pure modules** (e.g., via `cond`, early-return `let` checks, or a small custom short-circuiting helper—note that `clojure.core/some->` only short-circuits on `nil`, not on truthy error maps!).
- **Why not throw internally as the default?**
  - It conflates control flow with exceptional failure, forcing module boundaries to carefully distinguish "expected internal `ex-info`" from "unexpected `ex-info` thrown by a bug or dependency (e.g., Malli)."
  - Catching too broadly on the JVM (e.g., `Throwable`) can swallow fatal JVM `Error`s (`OutOfMemoryError`, `StackOverflowError`).
  - `try`/`catch` differs across CLJ (`Exception`) and CLJS (`:default`), and throwing does not cross async JS Promises/callbacks cleanly.
- **Keep a narrow escape hatch:** Do not ban internal tagged exceptions dogmatically. A narrowly tagged sentinel `ex-info` (e.g., `{::bailout true :error ...}`) caught *only* when that tag matches is completely reasonable for genuinely deep recursive-descent parser bailouts or for **aborting a SQLite transaction** (see Section 7). Standardize the *public boundary contract*, and benchmark before making performance claims about internal mechanisms.

#### C. Vetting "catch unexpected bugs inside the module and rethrow"
- **Do not add catch-and-rethrow boilerplate inside modules** just to forward unexpected exceptions. Let unexpected exceptions bubble naturally untouched! (On the JVM, rethrowing the same exception does not rewrite its stack trace, but needless `try`/`catch` blocks clutter `.cljc` code and risk accidentally catching the wrong class.)
- Catch an unexpected exception inside a module **only** if you are wrapping it in a new `ex-info` (preserving the original exception as `cause`) to attach safe, non-secret domain context (such as `:game-id` or `:ply`) that higher layers don't have.

#### D. Defining Unit-of-Work Boundaries
Because unexpected bugs and operational failures are handled at the "relevant unit of work," make each boundary explicit:

| Unit of Work | Expected Behavior on Unexpected Bug / Operational Failure |
|---|---|
| **HTTP request** | Log once with correlation ID + safe metadata; return sanitized `500` (or `503` for transient infra failure) without leaking internals. |
| **CLI command** | Print actionable error summary to `stderr`; exit with nonzero status code. |
| **Single benchmark game** | Catch & classify (`:infra/timeout`, `:infra/provider-error`, `:agent/illegal-move`, `:bug/unexpected`); preserve seed/transcript; never record an infra outage as an agent loss. |
| **Benchmark run** | Apply an explicit policy (abort on engine bug or systemic provider failure; continue and report excluded/retried games for isolated transient failures). |
| **Background email job** | Retry transient SMTP failures with bounded backoff and deduplication; dead-letter or log permanent failures. |
| **Browser event / Replicant render** | Catch around top-level dispatch/render so the UI degrades cleanly instead of freezing; optionally report sanitized diagnostics. |
| **Application startup** | Fail fast on invalid config, missing secrets, or incompatible DB schema. |

#### E. Disjoint Return Shapes (Success vs. Error)
If a function returns `{:error :engine/invalid-move ...}` on failure and a plain map on success, note a subtle Malli/Clojure trap: **Malli map schemas are open by default.** A schema `[:or GameStateSchema ErrorSchema]` will accept a map that accidentally contains *both* `:ply` and `:error`, and cannot force callers to handle both branches exhaustively.
- **Recommendation:** Either use a clearly discriminated result envelope for fallible operations (`{:ok true :value ...}` / `{:ok false :error :engine/invalid-move :details {...}}`), or reserve a namespaced error key (e.g., `:katak/error`) and make success and error schemas explicitly mutually exclusive (e.g., closed or forbidding `:katak/error` on success maps). Verify callers handle errors via behavioral tests.

#### F. Open Ambiguity: Inline `:description` vs. Separate Error-Catalog `.cljc` File
- **Explanation:** Putting prose sentences inside core engine/notation modules couples pure logic to UI tone, wording, and future localization—and tempts tests into brittle string assertions. On the other hand, a static `{:error-key "fixed string"}` map cannot interpolate useful context from `:details` (such as *which* square is occupied or *which* token failed at line/column).
- **Recommendation:**
  1. Have core modules return structured data only: `{:error :engine/invalid-move :details {:move ... :reason :square-occupied}}` (omit UI prose from pure modules; tests assert on `:error` and `:details`).
  2. Provide a dedicated shared `.cljc` error-formatter module (e.g., `katak.errors.interface`) with a dispatch function `(format-error err)` that interpolates `:details` into clear human-readable text (with a safe fallback for unknown keys). Different surfaces (CLI, Replicant UI, LLM move-retry prompt) can share the default formatter or override wording per audience.
  3. Add a unit test verifying every documented error keyword has a formatter entry.

---

### 2a. Logging & CLJC -> CLJS Client Errors

**Open questions:**
1. How should logging work, including getting email summaries of production bugs?
2. Should bugs in `.cljc` code running in the browser (CLJS) be sent back to the server to log?

#### A. Server-Side Logging (CLJ)
- **What you need:** Structured log events (timestamp, level, event/namespace, safe context map, exception details) written to `stdout`/`stderr`, plus unified capture of Java library logs (e.g., HTTP server, JDBC/HikariCP) via **SLF4J**.
- **Realistic options:**
  - **Telemere (`com.taoensso/telemere` + `com.taoensso/telemere-slf4j`):** Modern Clojure/CLJS telemetry & structured logging library with built-in filtering/transforms (`:xfn`), sampling, and rate limiting. Requires deliberately configuring an output encoder (e.g., JSON) and choosing **one** SLF4J provider (`telemere-slf4j`) so you don't create competing SLF4J bindings or bridge loops.
  - **SLF4J + Logback (with JSON encoder) + `clojure.tools.logging`:** Standard JVM baseline. Note that `clojure.tools.logging` selects a backend dynamically based on what's on the classpath (verify it binds to your intended provider), and it does not natively structure arbitrary data maps without a helper or MDC layer.
  - **`com.brunobonacci/mulog`:** Event-centric structured logging; note it is a separate event system rather than automatic SLF4J capture for Java libraries.
- **Fit with `devenv.nix` (`katak-run`):** Because `katak-run` targets `systemd` on Linux, writing structured JSON lines to `stdout` lets `journald` capture and rotate logs cleanly (`journalctl -u katak`). Note that `journald` stores stdout JSON as message text rather than automatically indexing arbitrary JSON keys as native journald fields, so querying relies on `jq` or a log shipper if needed later.
- **Keep log streams conceptually distinct:** Separate *application bugs*, *operational/infra failures*, and *benchmark match records* (benchmark data is experimental output, not application debug logs).

#### B. Email Summaries of Production Bugs
- **Avoid per-exception emailing:** Sending an email inside an exception handler risks inbox/SMTP floods during a bug loop or traffic spike.
- **Low-ops pattern for a solo VPS:**
  - Do **not** store error digests in the same SQLite database that the web app depends on—if the database is locked, full, or failing, error recording fails right when you need it most.
  - Instead, either (a) run a periodic `systemd` timer that scans recent structured error logs (`journalctl`), deduplicates by error fingerprint (exception class + top app frame + error key), and emails a daily summary (plus a strictly rate-limited immediate alert for novel critical errors), or (b) adopt a dedicated error tracker (e.g., Sentry free tier or self-hosted GlitchTip) once the web app is in production, which also handles JS source maps and deduplication out of the box.

#### C. CLJC -> CLJS Browser Bug Reporting
- **Short answer:** **Yes, once the correspondence web app is live**—otherwise client-only bugs in the UI or shared `.cljc` engine fail invisibly. Defer building it until the web phase.
- **How to design it defensively:**
  1. **Capture boundary:** Register `window.onerror`, `window.onunhandledrejection`, and a top-level guard around your Replicant dispatch/render cycle.
  2. **Transport:** Post to a dedicated server endpoint (e.g., `POST /api/client-errors`). `navigator.sendBeacon` is convenient during page unload, though it is best-effort with payload/queue limits and provides no application-level response handling; regular fire-and-forget `fetch` gives better control during normal sessions. **Always guard the error reporter so its own network failures never recursively trigger another error report.**
  3. **Treat as untrusted public input:** Enforce strict payload size caps, strict schema validation, per-IP/session rate limiting, and **cardinality limits** on unique error fingerprints (so an attacker cannot blow up memory/disk/digests with random messages). Log client reports under a separate tag/stream so they cannot trigger server-down alerts.
  4. **Sanitize before sending:** Raw error messages, stack traces, URLs/routes, and full user-agent strings can still leak PII, tokens, or private game identifiers. Send `{:build-sha ... :route-template ... :error-type ... :sanitized-message ... :stack ...}` and never dump app state, cookies, or localStorage.
  5. **Source maps:** Archive release source maps per `:build-sha` offline (or in an error tracker) so minified `:advanced` stack traces can be demangled when debugging.

---

### 2b. Safeguarding Secrets in `ex-data`, Exceptions & Logs

**Open concern:** `ex-data` and exception payloads can accidentally capture API keys, session cookies, or authorization headers.

**Explanation & priority-ordered strategy:**
A common mistake is relying solely on a custom "redacting wrapper type" and assuming secrets can never leak. In practice, custom `toString` / `print-method` formatting does **not** stop JSON serializers using reflection, field inspection, already-revealed credentials interpolated into an exception message, HTTP client debug logs, or Malli `m/explain` holding onto the live object reference.

Use **defense in depth in this priority order** (following OWASP logging guidance):

1. **Exclude secrets at collection time (primary defense):** Never place credentials inside domain values, game states, or maps passed to logging/telemetry. Keep secrets isolated inside small adapter/client components (e.g., an LLM provider client or SMTP sender).
2. **Build allowlisted diagnostic summaries:** Never log or attach a raw Ring request map, outbound HTTP request map, or full config map to `ex-data`. Write explicit projection helpers (e.g., `(safe-http-context req)`) that select only safe fields (`:request-method`, **`:route-template`**—never raw `:uri` or query strings, which can contain reset/invite tokens or email addresses!—`:request-id`, `:status`). For LLM benchmark calls, log `:provider`, `:model`, `:status`, `:latency-ms`, `:token-usage`, never headers.
3. **Watch Malli `ex-data` carefully:** Malli validation and instrumentation exceptions embed offending inputs/arguments (and on output failures, both arguments and return values) inside `ex-data`. Project untrusted/request data to allowlisted fields *before* Malli validation, and strip/sanitize `ex-data` before logging.
4. **Configure serializers & logger transforms as a safety net:** Configure your logging transform (e.g., Telemere `:xfn`) and JSON/EDN encoders to recursively redact sensitive key names (`authorization`, `cookie`, `set-cookie`, `x-api-key`, `api-key`, `token`, `password`, `secret`) and truncate oversized payloads.
5. **Opaque wrapper type as an extra backstop (optional, not a guarantee):** Wrapping secrets in a JVM `deftype` (overriding `Object/toString`, plus `defmethod print-method` and `defmethod print-dup`—and `IPrintWithWriter` if ever needed in CLJS) with an explicit `(reveal s)` helper reduces accidental REPL/log printing. Note that an unreadable representation like `#<Secret>` is intentionally non-EDN-readable and should be explicitly rejected by wire serializers.
6. **Verify end-to-end with automated canary tests:** Inject a recognizable dummy secret (e.g., `"KATAK_CANARY_SECRET_999"`) through failing HTTP requests, failing LLM adapter calls, Malli validation errors, chained exception causes/suppressed exceptions, email digests, and client error reports—and assert that the canary string appears **nowhere** in any emitted output.

---

### 3. CLJC Considerations (Runtime Divergences & Footguns)

**Open ambiguity:** Which functions, types, and runtime behaviors diverge between Clojure (JVM) and ClojureScript (JS) in ways that affect Katak?

**Simple, practical reference for Katak's `.cljc` engine & notation modules:**

1. **Characters vs. 1-character strings (top footgun for Katak's notation parser):**
   - **CLJ:** `\a` is `java.lang.Character`; `(first "abc")` is `\a`; `(= \a "a")` is `false`; `(string? \a)` is `false`.
   - **CLJS:** There is no distinct Character type—`\a` is the 1-character string `"a"`; `(= \a "a")` is `true`; `(string? \a)` is `true`; `(char? "a")` is **`true`** for any 1-char string!
   - *Rule:* Never branch on `char?` vs. `string?` or compare characters with strings. Parse notation with explicit string slices (`subs` with bounds checks), portable regexes, or a tiny character-code helper (`#?(:clj (int c) :cljs (.charCodeAt s 0))`).
2. **Numbers, ratios, integer limits & bitwise operations:**
   - **Numeric equality & predicates:** `(= 1 1.0)` is `false` in CLJ and `true` in CLJS; `(int? 1.0)` is `false` in CLJ and `true` in CLJS (JS numbers are all IEEE-754 doubles).
   - **Ratios:** CLJS has no exact `Ratio` type (`(/ 1 3)` produces a `Ratio` in CLJ and a JS float in CLJS; `cljs.reader` can parse ratio syntax into a JS float). Avoid `/` for integer math. Note that `quot` still diverges on division-by-zero (`ArithmeticException` vs. `NaN`/`Infinity`) and values exceeding JS safe integers (`2^53 - 1`).
   - **Bitwise ops:** JS bitwise operations on normal numbers silently truncate to **32-bit signed integers**. If you ever consider 64-bit bitboards for Katak's checkerboard, JVM `long` bitboards will break in CLJS unless you intentionally design a dual-32-bit or `js/BigInt` representation with explicit interop/testing.
3. **`subs` bounds behavior:**
   - In CLJ, out-of-range or reversed indices in `(subs s start end)` throw `StringIndexOutOfBoundsException`. In CLJS (delegating to JS `String.prototype.substring`), out-of-range indices clamp and **reversed indices are silently swapped** (`(subs "abc" 2 1)` returns `"b"`!). Always validate indices before calling `subs`.
4. **Regexes (Java `Pattern` vs. JS `RegExp`):**
   - While modern CLJS translates certain leading flags like `(?i)`, Java-specific regex syntax (e.g., `\A`, `\z`, possessive quantifiers, certain Unicode classes) does not port cleanly. Stick to the common ECMAScript/Java subset and run every regex test on both JVM and Node.
5. **Unordered collections (`hash-map`, `hash-set`):**
   - Iteration order of unordered maps and sets is **unspecified** and can differ across runtimes (and across collection sizes). Never depend on map/set order in notation formatting, move ordering, hashing, or test assertions—sort explicitly using a canonical comparator.
6. **`random-uuid` and randomness:**
   - `(random-uuid)` exists in both CLJ `1.11+` and CLJS, **but their randomness sources differ**: JVM uses `java.util.UUID/randomUUID` (cryptographically strong), while CLJS uses `rand-int` (non-cryptographic!). Never use client-generated `random-uuid` as a security/auth token.
   - `rand` is not portably seedable across JVM and JS. Keep the game engine 100% deterministic; if shared `.cljc` code ever needs reproducible randomness (e.g., a client/server bot or seeded playout), inject a pure functional PRNG state using 32-bit-safe arithmetic.
7. **Exceptions, macros, concurrency & time:**
   - Keep `.cljc` modules free of `try`/`catch` (by returning domain errors as data), macro-free (CLJS has implicit macro loading in many cases, but pure functions + Malli data avoid compile-time macro friction entirely), stateless/single-threaded (no `future`, `ref`, `agent`, or locking), and free of `java.time`/`js/Date` (pass opaque UTC timestamps in at boundaries).
8. **Advanced Closure compilation (`:advanced`):**
   - Pure ClojureScript maps/vectors/keywords/sets survive `:advanced` property munging cleanly; JS interop (`.-prop`, `(.method obj)`) is where `:advanced` bugs hide. Keep zero JS interop in shared `.cljc` engine/notation modules.

**How to verify:** Run the shared `.cljc` test suite—including differential transcript/parity tests—on **both JVM and Node** starting in Phase 1 (see Section 6.2 and Implementation Sequence).

---

### 4. CLJS–CLJ Boundary ("EDN in transit! For simplicity & dev speed.")

**Decision vetted:** Use EDN as the wire format between the CLJS web app and CLJ server for simplicity and development speed.

**Verdict: Adopt with caveats (and clarify plain EDN vs. Cognitect Transit).**

#### Clarifying the terminology & options
In Clojure, **"Transit"** specifically refers to Cognitect's extensible wire encoding layered over JSON or MessagePack (`cognitect/transit-clj` + `transit-cljs`), which preserves Clojure types (keywords, sets, UUIDs, instants). **"EDN over the wire"** (`application/edn`) sends plain EDN text.
- **Plain EDN (`application/edn`)** is a solid, pragmatic starting choice for a correspondence web app: human-readable in DevTools and `curl`, zero translation layer for Clojure keywords/sets/maps, and fast to iterate on.
- **Transit (`application/transit+json`)** is an easy drop-in upgrade later if measured payload sizes or browser parsing latency (e.g., loading large replay histories or benchmark datasets) warrant it.

#### Required safety & contract caveats
1. **Never use `clojure.core/read-string` on untrusted input** (arbitrary code execution via `#=`). Use `clojure.edn/read-string` (CLJ) and `cljs.reader/read-string` (CLJS).
2. **Watch `clojure.edn` and `cljs.reader` subtleties:**
   - `clojure.edn/read-string` reads **only the first form** and silently ignores trailing data (verify EOF / reject trailing content when reading strict API payloads).
   - Passing `:readers {}` does **not** disable built-in readers (`#inst`, `#uuid`), and CLJS `cljs.reader` merges custom `:readers` into its default tag table (which includes additional tags). Enforce a strict post-parse Malli schema check on decoded values so unexpected types or tags are rejected.
   - Enforcing an HTTP body byte limit is necessary, **but bytes alone do not cap nesting depth or parser CPU cost** (a small string of deeply nested `[[[[...]]]]` can still blow the stack). Guard body size and reject pathological nesting.
3. **Separate wire parsing from domain validation:** Treat malformed EDN as a `:wire/parse-error`, schema-invalid decoded data as `:api/invalid-request`, and rule-invalid moves as `:engine/invalid-move`.
4. **Keep external/agent APIs decoupled:** `vision.md` describes a match-playing API for humans and agents without mandating HTTP JSON—if non-Clojure agents/LLMs later connect over HTTP, content negotiation via **[Muuntaja](https://github.com/metosin/muuntaja)** (supporting EDN, Transit, and JSON) makes adding JSON clean, provided you define explicit JSON conversion policies for keywords, namespaced keys, sets, integers, and error codes.

**How to verify:** Add boundary tests covering malformed EDN, trailing forms, unknown reader tags, oversized payloads, and valid round-trips across CLJ and CLJS.

---

### 5. Transitive Dependencies

**Decision vetted:** "I should check transitive dependencies occasionally and declare them explicitly so that I can spot and avoid conflicts & mismatches."

**Verdict: Revise — keep periodic auditing, but do NOT declare all transitive dependencies explicitly.**

#### Why blanket transitive pinning backfires in `tools.deps`
In `tools.deps` dependency expansion, **top-level dependencies always win**, even when a transitive dependency requests a *newer* version! (Otherwise, resolution considers eligible versions, exclusions, parent paths, and `:override-deps`.)
- If you copy every transitive dependency into `deps.edn`, upgrading a direct library later will silently stay pinned to older transitive versions you wrote down months earlier—creating *more* subtle runtime incompatibilities and maintenance churn rather than fewer.

#### Recommended dependency hygiene
1. **Declare every direct and runtime dependency you actually use:** Never piggyback on a library you `:require` (or depend on at runtime, like JDBC drivers or SLF4J providers) solely because another dependency happens to pull it in.
   - *Concrete example right now in Katak:* Malli `0.20.4` currently pulls `org.clojure/test.check 1.1.3` transitively. Once Katak writes `test.check` property tests directly, declare `org.clojure/test.check` explicitly under `:test`.
2. **Audit the resolved tree periodically:** Run `clojure -Srepro -Stree` (note: `-Srepro` ignores `~/.clojure/deps.edn`, it is *not* a lockfile) to inspect version skew, duplicate SLF4J bindings, or unexpected jars. Use `antq` to spot outdated direct dependencies (remembering `antq` checks version freshness, not full CVE advisories—pair with a vulnerability check when deploying publicly).
3. **Pin or exclude a transitive dependency *only* for a concrete reason:** Use `:exclusions` on the pulling dependency or a documented top-level pin/`:override-deps` when resolving an actual conflict, duplicate binding, or CVE—with a short comment explaining why so it can be removed later.
4. **If you adopt `:local/root` modules:** Add a small Babashka check (future `bb check-deps`) verifying that no two modules declare conflicting versions of the same direct dependency.

---

### 6. Verification

#### 6.1. Extended Agent Capabilities for Introspection

**Items in `Architecture-2.md`:**
1. Access to the Clojure REPL
2. Access to full context, specs, notes, tasks, etc.
3. Strong browser interaction tools (`TODO`)

##### A. Agent REPL Access (Vetting existing setup)
This is already well-grounded in [AGENTS.md](file:///Users/dan/projects/katak/AGENTS.md): single-owner `katak-nrepl` on loopback, `clojure-mcp` isolated via `-Srepro -T:mcp`, explicit `cwd` verification via `list_nrepl_ports`, `:cljfmt false`, and fresh-process verification as the final authority.
- **Two reminders to preserve as the codebase grows:**
  1. **JDK 25 interruption limit:** Because nREPL timeouts cannot guarantee stopping an uncooperative CPU loop on JDK 25, enforce explicit step/node/time budgets in every search, fuzz run, and benchmark helper invoked from the REPL.
  2. **Umbrella classpath blind spot:** If you adopt `:local/root`, the dev REPL's umbrella classpath won't catch missing per-module `deps.edn` entries—always confirm with fresh isolated test runs.

##### B. Persistent Context (Critical gap in `Architecture-2.md`)
`readme.md` and `vision.md` treat version-controlled context (`context/`) as a core pillar of the 80% LLM / 20% human development model, yet `Architecture-2.md` doesn't specify how to prevent context drift or conflicting documents. (Even today, `context/archive/architecture.md` vs. `deps.edn` vs. `architecture-2.md` creates ambiguity about which layout is authoritative.)

**Recommended lightweight context governance:**
- **Explicit authority tiers:**
  - *Authoritative (human-approved):* `context/specs/` (game rules, notation spec, API contracts) and active Architecture Decision Records / `context/notes/` decisions.
  - *Advisory / research:* `context/llm-notes/` (audits, assessments, walkthroughs—clearly non-binding until promoted into a spec/decision).
  - *Historical:* `context/archive/` (excluded from default agent prompts unless explicitly requested).
- **Small context index:** Keep a concise `context/INDEX.md` listing authoritative files and when an agent should load each one, so agents load relevant context selectively rather than stuffing stale docs into prompts.
- **Link decisions to enforcing checks:** Wherever an architectural rule matters (module boundaries, error shapes, secret redaction, SQLite transactions), record the exact test or linter command that enforces it.
- **Define revisit triggers:** Each major decision should note what observation would cause you to revisit it (e.g., payload latency, concurrent writer contention).

##### C. Browser Interaction Tools (`TODO` — Explanation & Recommendation)
Defer until Phase 4 (Correspondence Web App), then separate two distinct needs:
1. **Interactive agent debugging:** Playwright (e.g., via Playwright MCP or CLI) giving agents ARIA/accessibility-tree snapshots (far cheaper and less brittle than raw HTML scraping), console/page-error capture, failed network request capture, and screenshots for visual checkerboard/piece alignment checks.
2. **Automated CI verification:** Version-controlled Playwright E2E tests (run via `pnpm` in Katak's existing `web` `devenv` profile) against the **`:advanced`-compiled release bundle**, failing automatically on any uncaught console/page error or unexpected HTTP 5xx.
- **High-leverage dev aid:** Expose a dev-only route or URL parameter that loads any Katak notation string directly into the board UI so both agents and E2E tests can jump straight to endgames, edge-case captures, or long replays without clicking through 40 moves.

---

#### 6.2. Testing (Malli Property Testing, CLJS/Node & Replicant)

**Open questions:**
1. How can Malli assist with property testing (fuzzing, property tests, behavioral tests, E2E)?
2. How to test CLJS effectively—is `shadow-cljs` `:node-test` good, and can it test `:advanced` compilation?
3. How do you test Replicant?

##### A. Malli + Property Testing & Fuzzing
Malli integrates with `org.clojure/test.check` via `malli.generator` (`mg/generator`, `mg/generate`, `mg/check`, `mg/function-checker`) and `malli.instrument/check`.
- **Know the limits of schema-driven generation:**
  - Custom predicates or unsupported schemas can throw `:malli.generator/no-generator` unless you attach `:gen/gen` (or `:gen/fmap`) metadata.
  - A `GameState` schema checks *structural* shape (board dimensions, turn keyword, integer ply), **not** *game-rule reachability* (valid piece counts, legal positions). Raw `mg/generator` output over `GameState` will mostly generate unreachable/illegal boards.
- **Use a balanced, non-contradictory test suite:**
  1. **External-boundary fuzzing (where Malli + arbitrary garbage shine):** Fuzz *decoders and external entry points* (`notation/parse`, HTTP/EDN decoders) with both Malli-generated and completely malformed inputs. Property: never throws an unexpected exception; always returns either valid decoded data or a structured error map.
  2. **Contract-checked function testing (`mg/check` / `malli.instrument/check`):** Use Malli's function checkers on pure helper functions whose input domains are well-captured by schemas. (Do *not* pass raw garbage strings to internal instrumented functions like `engine/apply-move` and simultaneously expect "no exception"—that's a contract violation, not a domain error; see Section 2A!)
  3. **Stateful legal-playout property tests (custom `test.check` generator):** Start from `initial-state` and generate bounded sequences of random choices from `(engine/legal-moves state)`, handling terminal states, maximum game length, deterministic move ordering, and shrinking. Assert invariants at every ply (schema conformance, piece/board invariants, legal moves accepted by `apply-move`, notation round-trip—being explicit about whether notation encodes a single *position* or a full *game transcript*). Always log/preserve failing seeds and minimized counterexamples.
  4. **Independent correctness evidence (essential!):** Self-consistency properties (`legal-moves` accepted by `apply-move`) cannot catch a bug shared by both functions. Anchor property tests with **human-reviewed reference positions** with known legal-move sets, known terminal outcomes, reference move-tree counts (`perft` from small positions), bug-regression fixtures, and differential tests if you ever write an optimized engine implementation alongside a simple reference one.
  5. **Behavioral tests using Katak notation:** Express curated game-rule scenarios directly in Katak notation so tests remain readable and auditable by both humans and LLMs.

##### B. Testing CLJS Effectively (`shadow-cljs` `:node-test` & `:advanced`)
- **Yes—`shadow-cljs` `:node-test` is the right primary tool** for running `.cljc` engine/notation tests and headless `.cljs` logic in Node (fits cleanly into the existing `web` `devenv` profile).
- **Correction on `:advanced` compilation:** `shadow-cljs`'s `:node-test` target delegates to `:node-script` and **does support `:advanced` release compilation directly**! You only need a single test build config (once `shadow-cljs` is added):
  ```clojure
  {:builds
   {:test {:target :node-test
           :output-to "out/node-tests.js"
           :autorun false}}}
  ```
  - Fast dev/CI run (`:none`): `pnpm exec shadow-cljs compile test && node out/node-tests.js`
  - Optimized release run (`:advanced`): `pnpm exec shadow-cljs release test && node out/node-tests.js`
  - **Verification check:** Confirm explicitly that the release build discovers and executes the expected test namespaces and exits nonzero on a deliberate test failure.
- **Start Node parity tests in Phase 1 (not Phase 4):** Because the engine and notation modules are `.cljc` from day one, running JVM + Node tests early catches CLJC divergences immediately rather than letting months of JVM-only assumptions pile up.
- **Still test the real browser release bundle later:** Node release tests catch Closure/JS engine bugs, but browser DOM/event/CSS behavior still needs Playwright against the browser release build once the web app exists.

##### C. Testing Replicant
Replicant **supports** pure hiccup view functions `(state -> hiccup)` and data-driven event actions—note that it does *not* enforce them mechanically (function-valued handlers and imperative lifecycle hooks are also allowed), so make pure views + declarative action data an explicit Katak UI convention.

That convention enables a clean **3-tier UI test pyramid**:
1. **Tier 1 — Pure data view & state-transition tests (primary, fast):**
   - Call `(ui/board-view state)` and inspect the returned hiccup data directly (using small custom helpers or the separate `no.cjohansen/lookup` library): assert rendered pieces, disabled controls, and emitted action data (e.g., `[:ui/select-square :e4]`).
   - Model state transitions as pure functions `(handle-actions state actions) -> {:state new-state :effects [...]}` and test multi-step user flows as pure data. If kept in `.cljc`, these tests run in both JVM and Node without a browser.
2. **Tier 2 — Headless DOM / string tests (optional, targeted):**
   - `replicant.string/render` can sanity-check HTML markup output, though it does not test DOM reconciliation or browser events.
   - `replicant.dom` under `jsdom`/`happy-dom` can test lightweight DOM lifecycle hooks, **but `jsdom` has no real layout engine** (SVG geometry, scroll positions, and visual layout still require a real browser). Skip Tier 2 unless you have non-trivial DOM hooks worth isolating.
3. **Tier 3 — Browser E2E smoke tests (Playwright against `:advanced` bundle):**
   - Cover critical user journeys end-to-end against the real server: auth, creating/joining a game, submitting a move, reloading to verify persistence, stepping through a replay, and checking responsive checkerboard layout.

---

#### 6.3. Performance Benchmarking & Compiler Warnings

**Open question:** Weigh benchmarking options, and check how `*warn-on-reflection*` and `*warn-on-boxed-math*` fit in.

##### Critical Correction on Compiler Warnings
1. **`*warn-on-boxed-math*` does not exist in Clojure.** The actual Var is `*unchecked-math*` set to `:warn-on-boxed`:
   ```clojure
   (set! *unchecked-math* :warn-on-boxed)
   ```
2. **Danger—this changes arithmetic semantics!** Setting `*unchecked-math*` to `:warn-on-boxed` **enables unchecked primitive arithmetic** in addition to printing boxing warnings. Ordinary checked `(+ Long/MAX_VALUE 1)` throws `ArithmeticException`; with `*unchecked-math* :warn-on-boxed`, it **silently overflows to `-9223372036854775808`**.
3. **Safe policy:**
   - Enable `(set! *warn-on-reflection* true)` broadly in JVM namespaces (safe, no semantic change). Note that `clj-kondo`'s reflection linter only checks whether the Var is set; actual reflection diagnostics come from the Clojure compiler itself.
   - Keep **ordinary checked arithmetic as the default**.
   - Use `*unchecked-math* :warn-on-boxed` only during targeted profiling/auditing sessions to spot hot-loop boxing, and enable unchecked arithmetic permanently *only* in proven-bounded inner loops covered by overflow/regression tests.

##### Weighing Performance Options (Decision Matrix)

| Question You Are Asking | Recommended First Tool | Notes |
|---|---|---|
| Did a change break move generation? | Reference positions + `perft` move-tree counts | Correctness gate before any optimization. |
| Did engine throughput regress across a refactor? | Bounded deterministic workload (e.g., fixed-depth `perft` or fixed-seed playouts) | Run in a fresh JVM process with explicit step/time budgets (JDK 25 REPL caution). |
| Where are CPU time and heap allocations going? | Sampling profiler (`clj-async-profiler` `:cpu` + `:alloc` flamegraphs) | Profile before guessing; allocation flamegraphs catch hidden seq/boxing overhead fast. |
| Is implementation A faster than implementation B? | Controlled **Criterium** comparison (`bench` / `quick-bench`) | Handles JIT warmup and GC noise far better than `(time ...)`. Pin your chosen Criterium version deliberately (watch API evolution on the `0.5.x` branch). |
| Is the browser web app responsive? | Browser performance measurements against the **`:advanced` release bundle** | Client perf isn't just for local bots—replay decoding, legal-move highlighting, large histories, excessive DOM diffs, and bundle startup all affect UX. |
| Are LLM / bot benchmarks valid and reproducible? | Match-level latency, token/cost, outcome, and failure-classification logs | Track operational metrics separately from engine CPU microbenchmarks. |

---

#### 6.4. Static Analysis (`clj-kondo`, `clj-kondo` + `malli`, `splint`, `clj-depend`)

**Open question:** Which combination of static analysis tools should Katak adopt?

| Tool | What It Actually Does | Recommendation for Katak |
|---|---|---|
| **`clj-kondo`** (pinned in `devenv.nix`) | Syntax, unused vars/imports, arity checks, CLJC branch validation, basic lints, configurable `:discouraged-namespace` / `:config-in-ns` rules | **Required baseline from day 1.** Run across all `.clj`, `.cljc`, and `.cljs` sources in fresh-process verification. |
| **`clj-kondo` vs. `clj-depend`** for module boundaries | `clj-kondo` can already flag cross-module `impl` imports using namespace groups + `:config-in-ns` + `:discouraged-namespace`. **`clj-depend`** adds explicit architectural layers, directional allowlists, and cycle detection (configured via regexes and namespace sets). | **Start with the smallest config that enforces your policy.** Before adopting both, test your exact allow/reject matrix (see below). If you only need "no cross-module `.impl.` imports," `clj-kondo` alone may suffice initially; add `clj-depend` when you want explicit multi-layer DAG rules and cycle enforcement. |
| **`malli` + `clj-kondo`** (`malli.clj-kondo/emit!`) | Generates static type/arity kondo config from `m/=>` schemas into `.clj-kondo/imports/metosin/malli-types-clj/config.edn`. **Caveat:** emitted types are lossy (e.g., constrained ints become `:int`; custom predicates become `:any`). | **Useful supplementary layer once core interfaces stabilize.** Regenerate via a task script before `clj-kondo` (keep generated cache gitignored) and treat as an addition to—not replacement for—runtime Malli checks in tests. |
| **`splint`** | Idiomatic Clojure & code-shape linter (catches redundant forms, suboptimal patterns common in LLM output) | **Introduce as advisory first.** Curate/disable opinionated rules carefully—some stylistic rewrites can subtly alter semantics (e.g., replacing a strict Boolean check with a truthy collection expression like `(seq x)`). |

**Concrete module-boundary test cases to verify your chosen tool:**
- `engine.interface` -> `engine.impl.moves` (**allow**)
- `engine.impl.moves` -> `engine.impl.board` (**allow**)
- `cli.interface` -> `engine.interface` (**allow**)
- `cli.interface` -> `engine.impl.moves` (**reject**)
- `engine.impl.moves` -> `cli.interface` (**reject**)
- Forbidden import inside `#?(:cljs ...)` reader conditional (**reject**)

---

#### 6.5. Runtime Verification (`malli` & Exception Architecture)

**Open question:** How should Malli runtime verification work alongside the exception architecture?

**Accurate Malli 0.20.4 mechanics & recommended strategy:**
1. **Be selective about where schemas live:** Do not blindly write verbose schemas and instrument every tiny helper. Prioritize high-value contracts: `GameState` & `Move`, notation parsing/formatting, match protocol records, persistence models, and external API boundaries.
2. **Understand how Malli actually behaves in `0.20.4`:**
   - `m/=>` only *registers* function schemas; instrumentation does nothing until you explicitly activate it *after* loading the target namespaces (and CLJS needs its own runtime setup).
   - `malli.instrument/instrument!` defaults to **throwing** on violations (fitting Katak's "internal contract violation -> exception" category), **whereas `malli.dev/start!` uses a pretty reporter that prints violations and continues by default!** Do not rely on `malli.dev/start!` to fail tests—configure a throwing reporter in your test runner.
   - `m/coercer` **throws `:malli.core/coercion` on failure by default**. At untrusted external boundaries where you want non-throwing domain error maps, use pre-compiled `m/validator` + `m/explainer` (with `m/decoder` for coercion) or pass a custom non-throwing error handler.
3. **Dev/test vs. production split:**
   - **Test runner:** Enable throwing instrumentation on selected module interfaces so cross-module contract bugs fail loudly during property and behavioral tests.
   - **Production & benchmarks:** Disable dynamic instrumentation on hot engine functions. Validate all untrusted external inputs (HTTP/EDN/JSON, notation strings, LLM API outputs, startup config) using **pre-compiled** Malli validators/explainers created at load time, converting failures into structured `{:error ...}` maps (never leaking raw secrets via `m/explain`!). If profiling later shows duplicated move-validation overhead inside bot search, expose a checked public `apply-move` alongside an internal unchecked fast path backed by the same rules implementation.
4. **Compose registries purely (no global mutation):** Follow the good note from `archive/architecture.md`—avoid `mr/set-default-registry!` across modules. Export pure registry maps from each module and compose them explicitly upward.

---

### 7. Open Question: How Do I Handle SQLite?

**Open question:** "Lots to learn! I'd think I should process data through pure functions first and then start writing only with finished ready good data. `BEGIN IMMEDIATE` for lock-upgrade errors?"

*(Builds directly on [db-fixes.md](file:///Users/dan/projects/katak/context/notes/db-fixes.md), which already flags JDK 25 native-access warnings, WAL mode, split pools, `BEGIN IMMEDIATE`, and persistent disk + Litestream.)*

#### A. Pure Functions + Transactions (and a Critical Interaction with Domain Error Maps!)
Your "pure core, write only valid data" instinct is right, with two crucial transactional rules:

1. **Short write transaction for fast read-modify-write (e.g., human correspondence move):**
   - You cannot read the game state *outside* a transaction, validate it purely, and open a second transaction to write without risking a race condition between concurrent requests.
   - Instead: open a `BEGIN IMMEDIATE` write transaction -> read current game row -> verify authenticated player, game status, expected revision, and pure `(engine/apply-move state move)` -> insert move + update game snapshot -> `COMMIT` -> send email notifications *after* commit.
2. **Never hold a write transaction open across slow work (LLM API calls, bot search, email/HTTP):**
   - Read game state + current `revision` (or `ply`) outside the write transaction -> run the slow LLM call or bot search -> open a short `BEGIN IMMEDIATE` transaction -> verify the game's `revision` hasn't changed, re-validate the move purely, write, and `COMMIT`. If the revision changed, return `{:error :db/stale-state}` and decide whether to retry.
3. **CRITICAL FIX — Returning `{:error ...}` from `next.jdbc/with-transaction` COMMITS!**
   - `next.jdbc/with-transaction` commits on any normal return and rolls back **only** on an exception (or explicit rollback-only marking). If a transaction writes anything and then returns `{:error :engine/invalid-move}`, **`next.jdbc` will commit the partial write!**
   - Choose one explicit pattern in `katak.db.interface`:
     - **Pattern 1 (Simplest):** Complete *all* reads and pure validation before executing the first `INSERT`/`UPDATE`.
     - **Pattern 2 (Explicit tx wrapper):** Build a small `with-write-tx` helper in `katak.db.interface` that inspects the result (or checks a rollback flag) and explicitly rolls back on domain error maps—or catches a narrowly tagged rollback `ex-info` thrown inside the tx and returns its `{:error ...}` map outside the tx.

#### B. How `BEGIN IMMEDIATE` Prevents Lock-Upgrade Errors (Accurate Model)
- By default, SQLite uses **`BEGIN DEFERRED`**: a transaction starts unlocked, acquires a read lock on the first `SELECT`, and later tries to upgrade to a write lock on the first `INSERT`/`UPDATE`.
- **In WAL mode (snapshot isolation):**
  1. Connection A opens a `DEFERRED` transaction and runs `SELECT`, pinning an older database snapshot.
  2. Connection B writes and commits a newer snapshot.
  3. Connection A tries to `UPDATE` from its now-stale snapshot.
  4. SQLite rejects the upgrade immediately with **`SQLITE_BUSY_SNAPSHOT`**—waiting on `busy_timeout` cannot help because A's snapshot is already outdated; A must roll back and retry.
  *(In classic rollback-journal mode, one RESERVED writer lock can coexist with SHARED readers, but two readers simultaneously trying to upgrade to writers hit a similar immediate lock-upgrade failure.)*
- **`BEGIN IMMEDIATE`** acquires the writer position *before* reading, ensuring the read sees the latest committed state and allowing `PRAGMA busy_timeout` to wait (within its timeout budget) if another writer is active. Note that SQLite does not guarantee fair queuing or zero contention—callers must still handle `SQLITE_BUSY` gracefully as an operational error.

#### C. Practical `next.jdbc` + `sqlite-jdbc` Details & Gotchas
1. **Start simple; scale pools when needed:**
   - For local CLI or single-process benchmark runs, a single SQLite connection (or simple serialized writer) is plenty—don't introduce dual HikariCP pools prematurely.
   - For the hosted correspondence web server (Phase 4), introduce a **single-connection write pool** (size 1) plus a separate **read-only pool** (`PRAGMA query_only = ON;`). Remember that **HikariCP's pool-acquisition timeout is separate from SQLite's `busy_timeout`**—configure and monitor both explicitly.
2. **Configuring `BEGIN IMMEDIATE` with `next.jdbc`:**
   - `next.jdbc` manages JDBC auto-commit while `sqlite-jdbc` (Xerial) chooses the SQLite `BEGIN` mode. Never run a raw `BEGIN IMMEDIATE` SQL statement inside an already-open `next.jdbc/with-transaction` (SQLite does not support nested `BEGIN`).
   - Instead, configure the dedicated writer datasource with Xerial's `transaction_mode=IMMEDIATE` (via `SQLiteConfig`), and **write a concurrency test** verifying serialization and rollback behavior against your exact pinned `sqlite-jdbc` version (Xerial's `SQLiteConnection` has non-obvious auto-commit/re-begin lifecycle behavior).
3. **PRAGMAs, Durability & `STRICT` Tables (Accurate Trade-offs):**
   - **Database-persistent (set on startup):** `PRAGMA journal_mode = WAL;`
   - **Per-connection (must apply to every new connection—verify via test rather than assuming semicolon-chained `connectionInitSql` works on every driver):**
     - `PRAGMA foreign_keys = ON;` (**OFF by default in SQLite!**)
     - `PRAGMA busy_timeout = 5000;`
     - `PRAGMA synchronous = FULL;` (**Recommended initial default for correspondence games.** Note: `synchronous = NORMAL` in WAL keeps the database structurally consistent, but recently acknowledged commits can be lost on OS crash or power loss. Switch to `NORMAL` only if measured write latency warrants accepting that durability trade-off.)
     - `PRAGMA query_only = ON;` (on the read-only pool).
     - Optional workload-tuned PRAGMAs (`temp_store = MEMORY`, `cache_size`, `mmap_size`) can be added later based on measurements.
   - **`STRICT` tables (`CREATE TABLE ... STRICT;`):** Good default to catch obvious type bugs, while remembering SQLite still performs lossless coercion (e.g., `'001'` into an `INTEGER` column stores `1`), restricts declared type names, and leaves `ANY` columns untyped.
4. **Data modeling & idempotency:**
   - An append-only `moves` table with `PRIMARY KEY (game_id, ply)` + a `games` snapshot table prevents duplicate ply numbers, **but does not provide HTTP request idempotency** (e.g., a retried client POST after a dropped response). Include an explicit `revision` column (which can also increment on non-move state transitions like resignation, timeout, or cancellation) and an idempotency key/token on move submissions.
   - Keep the hosted correspondence DB separate from local benchmark DBs. Batch bulk benchmark inserts inside explicit transactions.
5. **Version & JDK 25 checks:**
   - **SQLite WAL-reset bug:** SQLite fixed a rare WAL-reset corruption bug in `3.51.3+` (with backports). Because Nix's `sqlite3` CLI and `sqlite-jdbc`'s bundled native SQLite library are **independently versioned**, verify `SELECT sqlite_version()` through the actual JDBC connection once you pin `sqlite-jdbc`.
   - **JDK 25 native access (`--enable-native-access=ALL-UNNAMED`):** `devenv.nix` already passes this flag to `katak-run` (production), **but `katak-nrepl` and dev/test invocations do not inherit it**. Plan to add it to your future dev/test runtime alias when adding `sqlite-jdbc`, and verify native loading in the packaged Linux `prod-runtime` artifact.
6. **Migrations & Backups:**
   - Start with simple forward-only numbered SQL migration files tracked via `PRAGMA user_version` (or `migratus`).
   - Litestream is a great low-ops fit for a VPS, **but replication is asynchronous**—recent commits can still be missing after an abrupt host crash. Schedule periodic backup-restoration drills (restoring to a scratch DB and running `PRAGMA integrity_check;`). Also avoid long-running read transactions, which block WAL checkpoints and cause unbounded `-wal` growth.

---

## Cross-Cutting Architectural Gap: Benchmark Integrity & Bot Isolation

Because `vision.md` includes an **LLM agent benchmark**, a **bot-programming benchmark**, and **Bradley–Terry ratings**, two architectural concerns deserve early design notes alongside `Architecture-2.md`:

1. **Experimental reproducibility & failure classification:** Every recorded benchmark match should persist the engine/rules version, initial position, full move transcript, random seed / ordering policy, model/prompt/bot/config identifiers, time/token/node budgets, and an explicit outcome classification (`:win`, `:loss`, `:draw`, `:agent/illegal-move`, `:agent/timeout`, `:infra/provider-error`, `:bug/engine`). Never let infrastructure errors silently become agent losses that corrupt Bradley–Terry ratings.
2. **Execution isolation for the bot-programming benchmark:** Running LLM-generated bot code inside your shared development JVM or `katak-nrepl` session is unsafe (unbounded CPU/memory, filesystem/network access, JVM state mutation). Decide up front on an isolated execution boundary (e.g., separate bounded subprocess / sandboxed container or resource-limited worker process communicating over a narrow protocol with strict wall-clock and memory limits).

---

## Recommended Implementation Sequence

To keep feedback loops fast while honoring Katak's `.cljc` foundation and deferring speculative web/ops complexity:

| Phase | Focus | Key Architectural Deliverables |
|---|---|---|
| **1. Shared Engine & Notation** | Core `.cljc` correctness & parity | Finalize module layout (`deps.edn`), boundary enforcement (`clj-kondo` / `clj-depend` with allow/reject test cases), disjoint error contracts + error formatter, selected Malli schemas, deterministic reference fixtures + `perft` + stateful `test.check` tests, **both JVM and Node (`shadow-cljs` `:node-test` + release check)**, fresh-process verification command, and `context/INDEX.md`. |
| **2. CLI & Local Matches** | Playable local loop | Match orchestration, transcript format, bounded execution budgets, reproducible domain throughput workloads, Criterium / `clj-async-profiler` workflow, and operational error handling. |
| **3. Agent & Bot Benchmarks** | Reliable experiments | Provider adapters, canary-tested secret protection, reproducible match metadata + failure classification, simple single-connection local SQLite storage, Bradley–Terry rating pipeline, and isolated bot execution boundary. |
| **4. Correspondence Web App** | Replicant + HTTP + concurrent DB | Replicant pure-data conventions + Tier 1 tests, Playwright browser E2E against `:advanced` bundle, auth & safe wire protocol (EDN / Muuntaja), concurrent SQLite (`BEGIN IMMEDIATE` + explicit rollback handling + idempotent move submission), and defensive client error reporting. |
| **5. Hosted Operations** | Production hardening | Uberjar packaging (`build.clj`) + verified Linux `prod-runtime` native SQLite loading, durability (`synchronous=FULL`) & migration runner, Litestream backup-restoration tests, structured logging, and out-of-DB error summaries/alerting. |
