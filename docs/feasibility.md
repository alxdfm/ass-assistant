# Feasibility

> The host side and everything marked "untested" below were written from documentation,
> without access to the host or real models.

## Hardware

- **Host**: Ubuntu 24.04 with a GPU (8 GB VRAM or more recommended). Runs only Ollama.
- **VM** (minimum): KVM, Ubuntu 24.04, 4 vCPU, 8 GB RAM, at least 10 GB free disk, no GPU,
  headless; audio input only if you want voice (see Voice).

## GPU path

- If your GPU is not supported by ROCm, use **Vulkan** (the kit installs the Ollama tarball without
  the ROCm bundle and relies on Vulkan).
- With an iGPU and a dGPU, select the dGPU with `GGML_VK_VISIBLE_DEVICES=<index>`
  (`host/02-harden-ollama.sh --vk-device N`). Find the index with `vulkaninfo --summary`.
- `OLLAMA_VULKAN=0` disables Vulkan.
- GPU-specific failures are reported upstream for some cards and Ollama versions. The kit pins
  v0.40.18; if the GPU is not used, compare the Ollama logs with the upstream issue tracker.
- Reporting VRAM may need `cap_perfmon`; `setcap` is neutralised by `NoNewPrivileges=yes`.
  An optional `AmbientCapabilities=CAP_PERFMON` is untested.

## VRAM

- `qwen3.5:4b`: 3.3-4.0 GB, fits in 8 GB with `num_ctx 8192`.
- `qwen3.5:9b`: 6.6-7.6 GB, tight; likely partial CPU offload.
- `bge-m3` runs on the host CPU (`num_gpu: 0`) to leave VRAM to the chat model; 1024 dims.

## Voice

whisper.cpp `small` (about 466 MB) on 4 vCPU is slow-ish: measure it. Fall back to `base` or
`small-q5_1` (`WHISPER_MODEL_NAME`). Audio input in a headless VM depends on the QEMU audio
backend on the host; it may record silence.

## Disk budget (VM)

| Item | Size |
|---|---|
| `node_modules` | about 70 MB (about +246 MB if `googleapis` were used) |
| pgvector image | about 170 MB compressed |
| whisper.cpp + model | about 0.5-0.8 GB |
| `nginx:stable-alpine` (policy test) | about 50 MB |

Reclaimable Docker images may free more space; cleaning them is the user's call. This project never prunes automatically.

## Headless constraints

- No desktop: OAuth needs an SSH tunnel ([ADR 0003](decisions/0003-headless-google-oauth.md)).
- No GPU in the VM: all model calls go through the host proxy.

## Untested

Host configs (hardening options, Vulkan bundling in the Ollama tarball, nginx drop-in, ufw),
real models and GPU use, voice recording and transcription, and Google OAuth and event creation.
No `src/` module is tested against real models or Google. Automated tests (fake Ollama, throwaway
database, stubbed Google client) cover most of `src/`; behaviour the Spec contract marks "Specified (not tested)" (for example `cancelarChamadas`, the `ingest` edge cases) is not asserted. Also not covered: `login-google`, voice recording and transcription
in `voz` (only the missing-configuration error is tested), and the keyboard-only behaviour of `main`
(Ctrl+C, Ctrl+D, discarding type-ahead; the tests drive it through redirected input).
