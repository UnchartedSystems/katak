# Vision

This repository is intended for the development of a reproducible clojure & clojurescript project for a discrete 2-player abstract strategy game named Katak.

## Project Components:
 - A CLJC headless game engine that compiles to Clojure & Clojurescript
 - A CLJC notation system for generating and parsing a succinct syntax to game state.
 - A CLJ match playing system, for humans or agents over API.
 - A CLJ Agent benchmark system with a Bradley-Terry skill rating system, a matchmaker, and a logging system.
 - A CLJ Agent bot-programming benchmark, that leans on the systems built in the CLJ agent benchmark.
 - A CLJ Display system for humans to read matches in the CLI
 - A CLJS Correspondence game web app, with matchmaking, a bot, email notfications, and game replays.
 - A CLJS benchmark writeup integrated into the katak correspondence app for agents and agent bots.
 
Some of these modules will be used locally, and others will be used in a production setting on a paid hosted server. A lightweight modular monorepo design might help lower the complexity and weight of a production deployment.

All of the CLJS web oriented elements of the project are longer term.

## Project Development Goals:
 - A configurable reproducible build & dependency system. The configuration within this repository should be enough to enable a rapid setup. This system needs to work well on Mac OS & a Linux Server, it also needs to be configured well enough to enable a strong developer experience on mac, and a robust lightweight experience on a linux server.
 - A well designed error-handling system that integrates well with interface oriented modules driven by a modular monorepo design.
 - A deep verification & feedback system for agentic development. Testing, malli schemas, clj-kondo static analysis, modular monorepo with :require constraints, performance logging, an agent REPL, adversarial review, agent browser interaction, property tests + behavioral tests + end-to-end tests, etc etc etc.
 - Persistent relevant context for agents that isn't lost in prompts, can be reused for LLM review, and is version controlled. feature specs, tasks, vision & plan documents, research, etc.
- A strong developer experience. 

## Stack First Impressions

These are early tentative technology choices, these can change if there are better options.

Reproducibility: devenv + deps.edn + jar

Database: SQLite +  HoneySQL + nextjdbc

Web App: shadow-cljs, replicant, pnpm, ???
