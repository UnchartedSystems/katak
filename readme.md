# Katak

Katak is an abstract strategy game I designed for 2 players that can be played over a conventional checkerboard. 

TODO: link to my printed physical board.

My goal with this digital rendition of Katak is to create:
 - A web app for correspondence games & replays.
 - A CLI player with bot & llm support.
 - An LLM benchmark to test skill at playing Katak
 - An LLM benchmark to test skill at developing Katak bots
 
My other goal with this project is to assess a certain model of software development:
 - Reproducible builds using Nix & devenv
 - A modular monorepo design with specified interfaces & modular dependencies using :local/root
 - Pure data oriented web development with Replicant
 - Testing oriented towards property tests & behavioral tests across module interfaces
 - 80%:20% LLM:Human code.
 - Full version controlled context, LLM prompts are concatenations of persistent files that can be shared across models for adversarial review.
 - Layers of verification systems & constraints to provide extensive automated feedback & guidance to agents.


Development notes are organized under 'context/', notes outside of 'context/llm-notes' are written by humans.
