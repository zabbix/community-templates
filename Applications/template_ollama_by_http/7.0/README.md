# Ollama by HTTP

## Overview

This template watches an [Ollama](https://ollama.com) server with its own HTTP API. No agent, no script, nothing to install.

It answers three questions:

- Is Ollama up?
- Which models are loaded, and how much memory do they use?
- How fast does a model answer? (optional)

## Tested versions

- Zabbix 7.0.33 and 8.0.1
- Ollama 0.40.26, with `mistral:7b` and `qwen3.5:4b`, on servers without a GPU

## Setup

1. Zabbix must reach the Ollama API. By default Ollama only listens on `127.0.0.1`. To open it, set `OLLAMA_HOST=0.0.0.0` on the Ollama server.

   Ollama has no password. Open the port only to your Zabbix server or proxy.
2. Import the template and link it to a host. The IP or DNS name of the host interface must be the one of the Ollama server.
3. If you changed the port, set `{$OLLAMA.PORT}`.

### Speed test (optional)

It asks a model to count from 1 to 50 and stops after 32 tokens. It is disabled by default because it really runs the model: it uses the GPU, and the model stays in memory for a while (5 minutes by default in Ollama).

1. Set `{$OLLAMA.TEST.MODEL}` on the host, for example `mistral:7b`.
2. Enable the item `Ollama: Get speed test`.

Pick a model that you already use. If you load it with a special context size, Ollama can load it again for the test.

## Macros

| Name | Default | Description |
|---|---|---|
| `{$OLLAMA.SCHEME}` | `http` | http or https. |
| `{$OLLAMA.PORT}` | `11434` | Port of the API. |
| `{$OLLAMA.MODEL.MATCHES}` | `.*` | Models to discover. |
| `{$OLLAMA.MODEL.NOT_MATCHES}` | `CHANGE_IF_NEEDED` | Models to leave out. |
| `{$OLLAMA.TEST.MODEL}` | | Model of the speed test. |
| `{$OLLAMA.TEST.INTERVAL}` | `1h` | Time between two speed tests. |
| `{$OLLAMA.TEST.TIMEOUT}` | `60s` | Longest time for one speed test, loading included. |
| `{$OLLAMA.SPEED.MIN}` | `1` | Alert when the speed is under this number of tokens per second. |

## Items

| Name | Key | Source |
|---|---|---|
| Ollama: Status | `ollama.status` | `/api/version` |
| Ollama: Version | `ollama.version` | `/api/version` |
| Ollama: Installed models | `ollama.models.installed` | `/api/tags` |
| Ollama: Installed models, disk size | `ollama.models.installed.size` | `/api/tags` |
| Ollama: Loaded models | `ollama.models.loaded` | `/api/ps` |
| Ollama: Loaded models, memory | `ollama.memory` | `/api/ps` |
| Ollama: Loaded models, GPU memory | `ollama.memory.gpu` | `/api/ps` |
| Ollama: Speed | `ollama.speed` | `/api/generate` |
| Ollama: Speed test, loading time | `ollama.test.load` | `/api/generate` |
| Ollama: Speed test, total time | `ollama.test.total` | `/api/generate` |

The GPU memory is the `size_vram` that Ollama gives. If it is lower than the memory, a part of the model runs on the CPU, and this is often why it is slow. On a server without a GPU it is not always 0: I saw 2.7 GB on a CPU with AMX.

## Discovery

`Ollama: Model discovery` finds the installed models. For each one:

| Name | Key |
|---|---|
| Ollama: Model [{#MODEL}]: Loaded | `ollama.model.loaded["{#MODEL}"]` |
| Ollama: Model [{#MODEL}]: Memory | `ollama.model.memory["{#MODEL}"]` |

## Triggers

| Name | Severity | When |
|---|---|---|
| Ollama: API is not answering | High | No valid answer for 3 minutes. |
| Ollama: Version has changed | Information | Close it by hand. |
| Ollama: Answers are slow | Warning | The last 3 speed tests are under `{$OLLAMA.SPEED.MIN}`. |

## Author

Sitraka FORLER ([Sitraka17](https://github.com/Sitraka17))
