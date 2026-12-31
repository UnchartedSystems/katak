# Architecture

Quick reasons I'm considering a lightweight modular monorepo:
 - Creating constraints and verifications that enforce that modules will only interact over well-specced & tested interfaces provides assurances about the output of coding agents.
 - A modular monorepo seems to fit the problem domain, this project aims to build many orthogonal bits of functionality, and architecture that make coupling explicit is valuable here.
 - I'm going to have to deploy this thing and I'd be better off if I'm not wrangling dependencies that are only used for benchmarks and cli match runners that aren't intended for a hosted production server in the first place.
 - I'm thinking about making a clojure abstract game benchmarking library afterwards, and so higher friction for lower long-term coupling strikes me as a valuable trade.
 - This seems like a useful way to extend my understanding of tools.deps
 - The friction associated with polylith seems too high for a project of this size. I think at my scale I can get 70% of the benefits for %30 of the cost. Devenv was a similarly pragmatic choice.
 
## Loose architecture ideas

### A pure shared CLJC engine

Reasoning:
 - The benefits are obvious: I can write one game engine and notation system and then have ~perfect synchronization between the web app and the server for free. The cost tends to be that CLJC can be full of footguns, but I think tooling has improved.

Notes:
 - clj-kondo can analyze as both Clojure & Clojurescript, including with reader conditional branches.
 - You can write tests in CLJC that execute tests in both runtimes.
 - Investigate 'node cljs test suite'?
 
Open Questions:
 - Error handling?
 - Concurrency? (must be upstream of CLJC interface?)
 - Interaction with advanced optimized cljs builds.
 
### Modular configuration & deps with :local/root deps.edn

Reasoning:
 - Creating constraints and verifications can enforce that modules will only interact over well-specced & tested interfaces. This way we get some assurances about the output of coding agents.
 - A modular monorepo seems to fit the problem domain, this project aims to build many orthogonal bits of functionality, and architecture that make coupling explicit is valuable here.
 - I'm going to have to deploy this thing and I'd be better off if I'm not wrangling dependencies that are only used for benchmarks and cli match runners that aren't intended for a hosted production server in the first place.
 - I'm thinking about making a clojure abstract game benchmarking library afterwards, and so higher friction for lower long-term coupling strikes me as a valuable trade.
 - This seems like a useful way to extend my understanding of tools.deps
 - The friction associated with polylith seems too high for a project of this size. I think at my scale I can get 70% of the benefits for %30 of the cost. Devenv was a similarly pragmatic choice.

Notes:
 - I need to learn more about :local/root.
 - *"Keep one root build.clj parameterized by app: Instead of duplicating build.clj per app, expose e.g. clojure -T:build uber :app :server from root, binding b/ project-root to the selected app directory."* -> investigate this.
 - *"Respect -Srepro in every standalone module: Because your scripts in devenv.nix use clojure -Srepro (ignoring ~/.clojure/deps.edn), every module that supports bb test:isolated should declare org.clojure/clojure (checked for consistency by bb check-deps) and a minimal :test alias."* -> investigate this.
 - *"Keep a root umbrella deps.edn for dev, LSP, and katak-nrepl: Root deps.edn pulls every module via :local/root (and adds modules/*/test and apps/*/test under :test) so clojure- lsp, clj-kondo, katak-nrepl, and clojure-mcp have full cross-module navigation, refactoring, and fast single-JVM test execution. Keep :nrepl, :mcp, :dev, and :build aliases at the root only."* -> investigate this
 - What is 'build.clj'?
 - *"Malli fits a :local/root monorepo unusually well because schemas are data and registries compose without global mutable state: • Avoid mutating Malli's global default registry (mr/set-default-registry!) across modules—it introduces hidden load- order coupling that breaks isolated module tests and complicates CLJS builds. • Instead, have each module expose a pure registry map and compose upward along the DAG:"* -> investigate this.
 
Problems:
 - Unified vs isolated REPL? Tricky, needs more consideration through practice.
 - Dependency version drift across modules? Can I make a tool that can check this? This isn't worth thinking about too much yet.
 - Dependency

Open Questions:
 - What do I do about shared utility code? 
  
### Interfaces as the only entry-point to modules

Reasoning:
 - Strong constraint on model output. Interfaces can have malli schemas, tests, property tests, etc.
 - A guardrail against needless coupling.

Notes:
 - Use relative paths for module declarations.
 - I'll need clj-depend or clj-kondo to make these constraints work. I'll need to compare clj-depend with clj-kondo more meaningfully.
 - I'll need to refresh on property tests & behavior tests. As I shift towards the outer loop I should be less hands-on with explicit code and more hands-on with the design of verification through e.g. testing.
 
Open Questions:
 - 
 
## Open Questions?

### Error handling, exceptions, and CLJC errors.

What model of error handling might work best for this? Consider that a running server application might need to log errors but continue functioning. How might a solution differ or stay the same for expected states, like invalid moves, and unexpected states, like some unseen bug?
