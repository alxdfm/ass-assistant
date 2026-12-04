# Troubleshooting

| Symptom | What to check |
|---|---|
| `ECONNREFUSED 192.168.122.1:11434` | nginx down on the host, bridge IP missing, or the VM IP changed (set a static lease or rerun `host/03-setup-proxy.sh --vm-ip ...`) |
| Proxy returns 403 | Method, path or source IP not allowed. Run `npm run proxy:check` and read which request failed; only `POST /api/chat` and `POST /api/embed` from the VM IP pass |
| Proxy returns 502 | Ollama is down or nginx points to the wrong upstream port (must be `127.0.0.1:11435`) |
| 403 from Ollama itself | The `Host` header was not `127.0.0.1:11435`; never change it to `$host` in the template |
| `ollama pull` fails or times out connecting on an IPv6-only host (or with only an IPv6 DNS server) | The drop-in denies all IPv6 except loopback (`IPAddressDeny=::/0`): the service needs IPv4, or adjust the drop-in deliberately; then `daemon-reload` and restart Ollama |
| `ollama pull` fails with "operation not permitted", a connect timeout or a DNS error (on the host) | The service's `IPAddressDeny` blocks private networks, including a DNS server or HTTP proxy there. Use a resolver reached through loopback (the local DNS stub) or a public one, or adjust the drop-in deliberately; then `daemon-reload` and restart Ollama |
| Ollama cannot read or write models kept under `/mnt` or `/media` | `InaccessiblePaths` hides those directories from the service; keep the models elsewhere |
| `ufw` is active but the `ass_assistant` nftables table is installed | An earlier `04-firewall.sh` run did not recognise a translated `ufw status`. Run the nftables rollback (see [host-setup](runbooks/host-setup.md#04---firewall-root)), then run 04 again |
| GPU not used (`ollama ps` shows CPU) | Check Ollama logs for `vulkan`; add the `ollama` user to `render`; pick the dGPU with `host/02-harden-ollama.sh --vk-device N`; try the hardening rollback; search the upstream Ollama issue tracker for your GPU and Ollama version |
| `ufw` and libvirt NAT | Enabling `ufw` can break VM networking; the kit never enables it |
| `ECONNREFUSED ...5433` | `docker compose ps` / `npm run db:up` |
| DB authentication fails after recreating `.env` | The password must match the one the volume was initialised with; restore the old `.env` |
| `expected 1024 dimensions` | The embedding model changed; adjust the schema and re-process the data |
| Search is empty after changing the embedding model | The filter ignores vectors from other models; regenerate them |
| Init SQL was not applied | It runs only on an empty volume; apply `ALTER TABLE` manually |
| First answer very slow | The model is loading; compare with the second answer |
| Everything slow | `ollama ps` (on the host): model swapping or CPU use |
| Repeated invalid JSON | Simplify the prompt, test thinking, or try another model |
| Wrong date | Do not confirm; add the case to the evaluation |
| `arecord` fails or records silence | `arecord -l`; on a headless VM the QEMU audio backend on the host must provide an input |
| OAuth redirect fails | The SSH tunnel is down or the port differs from `GOOGLE_OAUTH_PORT` |
| `npm test` / `npm run check` red | Read the failing suite: each one loads only its own module, and the tests are the spec |

See also [host-setup](runbooks/host-setup.md) and [vm-setup](runbooks/vm-setup.md).
