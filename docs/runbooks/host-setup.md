# Host setup runbook

> **Untested.** This kit was written without access to the host. Every step below must be
> verified by you. Review every file before running it with `sudo`.

The host runs only Ollama (GPU via Vulkan) behind an nginx allowlist proxy. See
[ADR 0001](../decisions/0001-hybrid-topology.md).

## Prerequisites

- Ubuntu 24.04 host with the libvirt bridge `virbr0` (`192.168.122.1`) and the VM at `<VM_IP>`
  (its static DHCP lease; step 0). `--vm-ip <VM_IP>` is required by 03, 04 and `verify.sh`.
- Scripts 01-05 honour `DRY_RUN=1` (print commands, run nothing) and `--yes` (skip confirmation).
  `verify.sh` is read-only: it takes neither.

## Step 0 - static DHCP lease for the VM

In the VM: run `ip -br link` to find the interface name (`<VM_NIC>`, the one that has the VM's IPv4 address), then `ip -br link show <VM_NIC>` and note the MAC. On the host:

```bash
sudo virsh net-update default add ip-dhcp-host \
  "<host mac='<VM_MAC>' ip='<VM_IP>'/>" --live --config
```

Then renew the lease in the VM (reboot, or `sudo dhclient -r && sudo dhclient`).
Check: `ip -4 addr` in the VM shows `<VM_IP>`.
Rollback: `virsh net-update default delete ip-dhcp-host ...` with the same XML.

## Transfer and review

From the host: `scp -r <user>@<VM_IP>:<repo>/host ./ass-assistant-host`, or clone a reviewed
commit from GitHub (preferred: a compromised VM could have altered the files). Read every
script and file under `host/` before using `sudo`.

## Steps

Run `DRY_RUN=1 ...` first for each script.

### 01 - install Ollama (root)

`sudo bash host/01-install-ollama.sh [--version v0.40.18] [--yes]`

Installs Vulkan drivers, downloads the release tarball and checks its SHA-256 against the hash
pinned in `host/files/ollama-sha256.txt` (and against the release's own `sha256sum.txt`). It
checks the tarball members (only `bin/ollama` and `lib/ollama/`; no hardlinks, no setuid),
extracts into a staging directory under `/var/tmp`, then swaps `/usr/bin/ollama` and
`/usr/lib/ollama` (restoring the previous ones if the swap fails). It creates the `ollama` user,
installs the unit file if absent and enables the service (does not start it). No ROCm bundle,
and your user is not added to group `ollama`.
A version without a pinned hash is refused. **When bumping `--version`, add its hash to
`host/files/ollama-sha256.txt` in a reviewed commit and cross-check it with the GitHub release page.**
Check: `vulkaninfo --summary` lists the dGPU; note its index.
Rollback: Ollama's documented uninstall (see below).

### 02 - harden and start (root)

`sudo bash host/02-harden-ollama.sh [--vk-device N] [--yes]`

Installs `/etc/systemd/system/ollama.service.d/10-hardening.conf` (loopback bind,
`OLLAMA_NO_CLOUD=1`, filesystem/kernel/capability hardening; an optional tier 2 is shipped commented
out: enable one line at a time and check that `ollama ps` still shows the GPU), restarts Ollama and
checks that `:11435` is bound only to `127.0.0.1`. Use `--vk-device N` with the dGPU index.
The drop-in also denies the service private and link-local IPv4 networks and all IPv6 (`IPAddressDeny`):
Ollama's network is public IPv4 plus loopback. It also hides `/mnt` and `/media` (`InaccessiblePaths`),
so do not keep models there. The script warns before confirming if `/etc/resolv.conf` lists a
non-loopback nameserver: one on a private network or an IPv6 address makes `ollama pull` fail.
If Ollama does not come up, the script prints the rollback commands.
Check: the script prints the bind check, `systemd-analyze security` and GPU log lines.
Rollback: `sudo rm /etc/systemd/system/ollama.service.d/10-hardening.conf && sudo systemctl daemon-reload && sudo systemctl restart ollama`.

### 03 - proxy (root)

`sudo bash host/03-setup-proxy.sh --vm-ip <VM_IP> [--bridge-ip 192.168.122.1] [--port 11434] [--yes]`

Installs nginx if absent (stops it right after apt and removes its default site, which would
otherwise listen on port 80 on all interfaces; on failure the default site is never brought back
and, on a fresh install, nginx is left stopped), renders
`/etc/nginx/conf.d/ass-ollama-proxy.conf`, installs the bridge-wait helper and drop-in, tests
and reloads nginx.
Check: from the host, `POST http://192.168.122.1:11434/api/chat` returns 403 (host IP not allowed).
Rollback: remove the conf, the drop-in and `/usr/local/libexec/ass-assistant/wait-for-ip`, then `daemon-reload` and reload nginx.

### 04 - firewall (root)

`sudo bash host/04-firewall.sh --vm-ip <VM_IP> [--bridge-ip ...] [--port ...] [--yes]`

Without a host input filter, the VM can reach every host service that listens on all interfaces
(SSH, for example). The script never enables `ufw` (that can break libvirt NAT forwarding):

- **`ufw` active**: adds one allow rule for the proxy. Its default-deny incoming policy covers the
  other host ports. The script and `verify.sh` read `ufw status` untranslated, so localised hosts are
  detected correctly.
- **`ufw` inactive**: renders `host/files/host-firewall.nft.template` to
  `/etc/ass-assistant/host-firewall.nft` (default-drop for traffic from `virbr0`, except DNS, DHCP,
  ICMP and `<VM_IP>` to the proxy; the proxy port is also dropped from other interfaces), checks it
  with `nft -c -f`, loads it, and installs `ass-assistant-firewall.service` (re-enabled and then
  started on every run, never restarted). Only the input hook is used, so libvirt NAT forwarding keeps working. Never enable
  `nftables.service`: Ubuntu's `/etc/nftables.conf` starts with `flush ruleset`, which wipes the
  libvirt rules.

Migration: an earlier version of the script did not recognise a translated `ufw status`. If such a run
installed the nftables path while `ufw` was active, roll that path back (both commands below: the unit
may never have been started), then run 04 again.

Boot ordering (nftables path): the unit is `WantedBy=sysinit.target`, runs `Before=network-pre.target`
and `libvirtd.service`/`virtnetworkd.service`, and `libvirtd.service` has `RequiredBy` on it, so the
filter is loaded before the bridge and the VMs exist.

Fail-closed trade-off: if `/etc/ass-assistant/host-firewall.nft` is broken, the unit fails and
libvirtd and the VMs do not start until the file is fixed (re-run 04) or the unit is disabled.

With the table loaded, any additional VM-to-host service must also be added to the `from_vm` chain;
a `ufw allow` alone is not enough. Never enable `nftables.service` (see above).

Because `libvirtd.service` requires the unit, `systemctl stop` or `restart ass-assistant-firewall` also
stops libvirtd (and the VMs' network). To roll back use `systemctl disable --now ass-assistant-firewall`,
which does not stop libvirtd. To re-apply edited rules use `systemctl reload ass-assistant-firewall`
(ExecReload), never restart.

Rollback (nftables path):

```bash
sudo systemctl disable --now ass-assistant-firewall
# only needed if the unit was not active (its ExecStop already deletes the table)
sudo nft delete table inet ass_assistant 2>/dev/null || true
```

Check: `sudo nft list table inet ass_assistant` reports that the table does not exist.

### 05 - pull models (NOT root)

`bash host/05-pull-models.sh [--yes] [model ...]` (default `qwen3.5:4b bge-m3`)

Refuses root and any `cloud` tag, pulls through `OLLAMA_HOST=127.0.0.1:11435`, smoke-tests
chat and embeddings (1024 dims), and warns if `ollama ps` is not `100% GPU`. If a pull fails with
"operation not permitted", a connect timeout or a DNS error, see [troubleshooting](../troubleshooting.md).

### verify

`bash host/verify.sh --vm-ip <VM_IP> [--bridge-ip ...] [--port ...]` (read-only, non-root, degrades
gracefully). It checks the systemd hardening properties of Ollama, including `IPAddressAllow`,
`IPAddressDeny` (against the list in the shipped drop-in) and `InaccessiblePaths`. It also fails when
no host input filter is active and lists the listeners the VM can reach unless filtered.

Then in the VM: `npm run proxy:check`.

## Firewall

nginx allow/deny is the primary control for the proxy; `04-firewall.sh` (above) filters everything
else the VM could reach on the host. Both paths are untested on a real host.

## Host CLI

The host CLI must target the loopback port: `export OLLAMA_HOST=127.0.0.1:11435`
(then `ollama list`, `ollama ps`).

## Updating Ollama

Add the new version's hash to `host/files/ollama-sha256.txt` in a reviewed commit (cross-check it
with the GitHub release page), then `sudo bash host/01-install-ollama.sh --version vX.Y.Z`, then `sudo bash host/02-harden-ollama.sh`,
then `bash host/verify.sh`.

## Uninstall

Follow the uninstall commands in the Ollama documentation, then remove our files:
`/etc/systemd/system/ollama.service.d/10-hardening.conf`, `/etc/nginx/conf.d/ass-ollama-proxy.conf`,
`/etc/systemd/system/nginx.service.d/10-wait-libvirt-bridge.conf`,
`/usr/local/libexec/ass-assistant/wait-for-ip`; then `systemctl daemon-reload` and reload nginx.
If you used the nftables path of 04, also run its rollback and remove
`/etc/systemd/system/ass-assistant-firewall.service` and `/etc/ass-assistant/host-firewall.nft`.
