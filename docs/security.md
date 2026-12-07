# Security

The repository is public. This page is intentionally generic about what the host holds;
specifics are in local-only notes (`docs/private/`, not in the repo).

## Assets

- **Host**: sensitive assets and accounts. This is what the topology protects.
- **VM**: the notes database (personal text, unencrypted), Google `credentials.json` and `token.json`.

## Threats

1. **Prompt injection** through documents placed in `knowledge/`. Mitigation: the LLM has no
   tools; code validates all output; side effects need confirmation;
   deletion is never triggered by model output.
   Text in `knowledge/` can still sway an answer (answering has no side effects).
2. **Malicious npm dependency** running in the VM. Mitigation: small tree, `npm ci` with a lockfile, VM isolation.
3. **VM compromise pivoting to the host through Ollama.** Mitigation: the allowlist proxy.
4. **Ollama vulnerabilities.** History includes CVE-2024-37032 (path traversal via `/api/pull`).
   Other 2024 findings touched model management endpoints such as `/api/create` and
   `/api/push`; verify identifiers on NVD before citing them. Mitigation: those routes are
   not reachable from the VM, and Ollama is kept updated.

## Controls

- **Allowlist proxy**: nginx on the bridge IP, two routes, POST only, source IP pinned to the
  VM, 8 MB body limit, fixed `Host` header. Everything else is 403. Each route is forwarded with a
  fixed upstream URI and the query string is dropped, so Ollama never sees the client's spelling of
  the path or any query parameter.
- **systemd hardening** for Ollama: `ProtectHome`, `ProtectSystem=strict`, `PrivateTmp`,
  `NoNewPrivileges`, `ProtectKernelTunables/Modules`, `ProtectControlGroups`, `RestrictSUIDSGID`,
  `LockPersonality`, `RestrictRealtime`, an empty `CapabilityBoundingSet` and `OLLAMA_NO_CLOUD=1`.
  `IPAddressDeny` blocks private, carrier-grade NAT and link-local IPv4 networks and all IPv6
  (`::/0`); `IPAddressAllow=localhost` keeps loopback, public IPv4 addresses stay reachable for model
  pulls, and
  `InaccessiblePaths=-/mnt -/media` hides mounted and removable disks from the service.
  `PrivateDevices` (and other options that filter devices) are deliberately not set: they hide the GPU.
  A commented tier 2 is shipped in the drop-in; enable one line at a time.
- **Loopback bind**: Ollama listens only on `127.0.0.1:11435`.
- **Firewall**: `04-firewall.sh` adds a `ufw` rule if `ufw` is already active; otherwise it installs
  the `ass_assistant` nftables table (default-drop from `virbr0`, proxy allowed, input hook only so
  libvirt NAT keeps working). It never enables `ufw` or `nftables.service`. `verify.sh` fails
  when neither is active. The nftables unit loads before libvirt and blocks it from starting if the
  filter fails to load (fail-closed). See [host-setup](runbooks/host-setup.md#firewall).
- **Keep Ollama updated** (add the new version's hash to `host/files/ollama-sha256.txt` in a reviewed
  commit, then `host/01-install-ollama.sh --version vX`, then `02`, then `verify.sh`).
- **Models are pulled on the host only**, from the host terminal. No Ollama account sign-in and
  no `cloud` tags (they send data off-machine; `parseConfig` rejects them).
- **The human account is not in group `ollama`** (the official installer adds it; ours does not).
- **Host scripts are reviewed before `sudo`.** Trust direction: files copied from the VM to the
  host could have been tampered with if the VM were compromised; prefer a reviewed commit from
  GitHub.
- **Ollama install is pinned**: `01-install-ollama.sh` verifies the tarball against a SHA-256 stored
  in `host/files/ollama-sha256.txt` (and the release's `sha256sum.txt`), checks the tarball members and
  installs from a staging directory. The pinned hash gives authenticity relative to the reviewed
  commit (trust-on-first-pin); a hash published only next to the download would prove integrity alone.

## Google

- Scope `calendar.events` only. `token.json` and `credentials.json` are mode 600 and gitignored.
- Apps in "Testing" status have refresh tokens that expire after 7 days.
- Revoke access at the Google account permissions page.
- Event title and time leave the machine.

## Data at rest

The database is not encrypted. Backups are mode 600, written to gitignored `backups/`; store
them encrypted and off the VM, never commit them. Terminal logs may show filters and source names.
Deleting a note removes the row; earlier backups in `backups/` still contain it.

## Residual risks

- `/api/chat` and `/api/embed` request parsing is still reachable from the VM.
- Without a host input filter on `virbr0`, the VM reaches every host service listening on all
  interfaces (e.g. SSH). Mitigation: `ufw` active or the shipped `ass_assistant` nftables table
  (`04-firewall.sh`). `verify.sh` lists the exposed listeners.
- GPU denial of service (a heavy request can stall the host GPU).
- `IPAddressDeny`/`IPAddressAllow` are silently without effect if systemd cannot attach its cgroup
  eBPF filter; `verify.sh` checks the configured properties, not the enforcement. A DNS server or HTTP
  proxy on a private network, or an IPv6-only connection, makes model pulls fail.
- LAN peers that use public IPv4 addresses are not covered by `IPAddressDeny`.
- Any process in the VM can reach the proxy, and the VM also hosts other projects.
- `setcap` is ineffective under `NoNewPrivileges`; `AmbientCapabilities=CAP_PERFMON` is untested.
- All host-side controls are untested.

See also the local-only notes (`docs/private/`, not in the repo).
