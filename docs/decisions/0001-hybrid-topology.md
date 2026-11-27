# 0001 - Hybrid topology

## Context

The GPU is on the host (8 GB VRAM or more recommended). The agent/dev environment is a VM without
GPU. The host holds sensitive assets, so it is the thing being protected. Running everything
on the host would put npm dependencies and parsers next to those assets; running everything
in the VM means CPU-only inference.

## Options (ranked by risk, lowest first)

1. All in the VM, CPU only: safest, slow.
2. Hybrid with three mitigations (allowlist proxy, systemd hardening, updates).
3. Hybrid raw (Ollama exposed on the bridge): not recommended.
4. Everything on the host: worst.

## Decision

Hybrid (option 2). The host runs only Ollama, bound to `127.0.0.1:11435`, behind nginx on
`192.168.122.1:11434` that allows only `POST /api/chat` and `POST /api/embed`, only from the
VM IP `<VM_IP>` (its static DHCP lease). Ollama runs as a hardened systemd service. Ollama is kept updated.
Models are pulled from the host terminal only.

## Consequences

- The VM IP must be static (DHCP lease on the host, or rerun `03 --vm-ip`).
- The host CLI needs `OLLAMA_HOST=127.0.0.1:11435`.
- Updates are mandatory (Ollama has a vulnerability history).
- nginx start is tied to the libvirt bridge through a systemd drop-in.
- Host-side configuration is untested from the VM.
- Alternative for the future: a dedicated unprivileged nginx instance instead of the system nginx.

## Status

Accepted

## Date

2026-11-26
