# LLM+ AutoProfiler · Maximons

Old hardware becomes a measured network node.

LLM+ AutoProfiler profiles an older computer locally, builds an honest capability graph, selects the minimal sufficient local model configuration, and proves autonomy with atomic tasks. A tested computer becomes a Maximon with clear roles, limits, memory tiers and a signed graph in the future network.

## Start in one step

Windows users download the repository ZIP or clone the repository, unpack it, and double-click `START-HERE.bat`.

The current verified path is the Windows probe. It runs locally, installs nothing during measurement, sends no telemetry, and writes `hardware_profile.json` and `hardware_report.md`.

Linux and macOS entry points are prepared for the next stage. They do not yet promise the same verified probe as Windows.

## What it does

1. Measures CPU, RAM, GPU, VRAM, storage, power and installed runtimes.
2. Builds a capability graph in the browser without sending the profile to a server.
3. Shows Endurance and Decision axes.
4. Assigns roles such as Sentinel, Worker, Thinker, Night Batch and Coordinator.
5. Selects a minimal sufficient local configuration instead of the largest model.
6. Expands toward Maximon Start, runtime adapters, expert cache graphs and cache aware task routing.

## Memory hierarchy

Maximons treats memory as a system.

VRAM holds hot experts and layers.
RAM holds the dense model part, KV cache and warm expert cache.
NVMe holds cold experts and streams them when the router asks.
HDD is archive storage, not a promise of interactive speed.

A large MoE model is not automatically a fast chat on an old laptop. Placement, disk speed, cache heat, quality tests and allowed waiting time decide the honest contour.

## Repository layout

`START-HERE.bat` is the Windows entry point.
`start-here.sh` is the prepared Linux and macOS entry point.
`probe/` contains the local hardware probe and its documentation.
`site/` contains the standalone website files.
`matrix/` contains the capability matrix.
`measure/` contains contour measurement scripts (layer and expert sweeps, endurance log, proven_by summary). They measure speed and endurance only; nothing downloads without `-Download`, hashes check only with `-VerifyHash`.
`examples/` contains example profiles.
`docs/` contains architecture, roadmap, privacy and AI setup notes.
`assets/` contains demo media and public project assets.

## Current stage

Phase 0 is measurement and graph building.
Phase 1 is readiness and Builder.
Phase 2 is Autonomy Test.
Phase 3 is Offline Night.
Phase 4 is the Maximons network.

The Colibri inspired expansion adds Probe Plus, Maximon Start, runtime adapters for Ollama, llama.cpp and Colibri, Expert Graph, Night Prefetch and Cache Aware Network.

## Privacy

The probe is local and zero telemetry by design. Profiles must not contain serial numbers, usernames, computer names, MAC addresses, document paths or process command lines. Publishing a graph is optional and controlled by the owner.

## Status

This is the first public repository package. Real Windows validation on multiple machines is still required before speed forecasts and autonomy claims are treated as proven.

Russian documentation: `README.ru.md`.

## License

Apache License 2.0. See `LICENSE`.

## Companion repository

Maximons is one project developed in two repositories. This repository is the public face: the website, the verified Windows probe for ordinary users, releases and the Apache-2.0 license. The working hybrid contour lives in the companion repository: [ainsoosaar/maximons-autoprofiler](https://github.com/ainsoosaar/maximons-autoprofiler) with the LiteLLM smart-auto contour, the Maximons network scripts, the guard layer and Colibri and Jcode integration docs.
