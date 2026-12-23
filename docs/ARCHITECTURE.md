# Architecture

LLM+ AutoProfiler is built as a local first pipeline.

Probe measures hardware and runtime state.
Capability Matrix maps hardware to model classes, memory placement and honest limits.
Graph Builder turns a profile into roles, axes, constraints and edges.
Maximon Start will install only missing components after user consent.
Runtime Adapters will connect Ollama, llama.cpp and Colibri through one contract.
Autonomy Test will measure speed, memory, disk reads, fallback and task quality.
Report will update the graph with measured evidence.
Network routing will send whole atomic tasks to nodes with the right model, hot cache and proven quality.

Memory placement is a first class part of the graph. VRAM is hot, RAM is warm, NVMe is cold expert storage, HDD is archive storage.

The project does not promise that a huge model is a fast chat on an old laptop. It promises an honest contour and a test.
