# Mole Hindsight decision service

Mole's Ollama 0.30.10 does not expose System One and is not changed by this rollout.
This separate, private HTTPS service runs the Hindsight 1127 checkpoint on CUDA.
Hindsight uses it for reflect only. The ChatGPT writer, local recall reranker and background refresh remain unchanged.

## Stage before merging

1. On a trusted operator machine, run `sh generate-material.sh /path/to/new-private-directory` outside the repository. Never commit its output. Keep `ca.key` offline for renewal; do not copy it to Mole.
2. In the `hermes-ops` Bitwarden project, stage `HINDSIGHT_MOLE_DECISION_BEARER` from `bearer` and `HINDSIGHT_MOLE_DECISION_CA_PEM` from `ca.pem`. Keep both keys available before Flux reconciles. Do not print the bearer in command output.
3. On Mole (`data`), verify `hindsight-decision:1127-cu124` is the staged image containing checkpoint `75ac8fbc27d29b4a10a0dedc84ccfce9e71cc7f7`. Copy `compose.yaml` to `/mnt/tank/hindsight-decision/`. Put `serve-tls.py`, `bearer`, `server.key` and `server.pem` under `runtime/`. The container runs as UID/GID 65532: set directory traversal and file ownership for that identity, with `bearer` and `server.key` readable only by it and root. Run `sudo docker compose -p hindsight-decision -f /mnt/tank/hindsight-decision/compose.yaml up -d`.
4. Probe `https://10.10.20.20:18089/health` from the cluster with the staged CA: anonymous must return 401 and bearer-authenticated must return 200. Send only a synthetic System One payload before cutover. Confirm the server logs show CUDA, not CPU. Never add a public DNS route, ingress, public port forward or TLS bypass.
5. After merge, verify ExternalSecret Ready, the Hindsight rollout ready, and a synthetic retain, recall and reflect with a successful GPU decision trace. Confirm OpenAI remains the writer. If the canary fails or latency/quality regresses, revert the HelmRelease first through GitOps. Then stop the Mole compose service if no longer needed. Renew the leaf before its 365-day expiration and restart the service to load the new leaf.

Matched synthetic canary on the HTTP diagnostic route used the same Hindsight release, the same fixture, and `gpt-6-luna` through the isolated Codex proxy. The GPU path answered correctly in 4.67 s with one writer call and three traced GPU decisions; baseline answered correctly in 10.84 s with three writer calls. This is one fixture and does not establish broad accuracy or production OAuth latency.
