# Mole Hindsight decision service

Mole's Ollama 0.30.10 does not expose System One and is not changed by this rollout.
This separate, private HTTPS service runs the Hindsight 1127 checkpoint on CUDA.
Hindsight uses it for reflect only. The ChatGPT writer, local recall reranker and background refresh remain unchanged.

## Stage before merging

1. On a trusted operator machine, run `sh generate-material.sh /path/to/new-private-directory PRIVATE_BIND_IP` outside the repository. Keep `ca.key` offline for renewal; do not copy it to Mole.
2. In the existing `cluster` Bitwarden project, stage `HINDSIGHT_MOLE_DECISION_BEARER`, `HINDSIGHT_MOLE_DECISION_ENDPOINT` and `HINDSIGHT_MOLE_DECISION_CA_PEM` from `bearer`, `endpoint` and `ca.pem`. Never commit or print these values. ESO renders those values with the provider into one Secret. Without that Secret the API continues to start on writer-led reflect. If ESO sync follows pod startup, the new env only takes effect on the next controlled rollout.
3. On Mole, stage the app under `/mnt/tank/hindsight-decision/`. Build `sudo docker build -t hindsight-decision:1127-cu124-tls .` from the checked-in Dockerfile and record the resulting image ID. Put `serve-tls.py`, `bearer`, `server.key` and `server.pem` under `runtime/`; keep `compose.env` beside `compose.yaml`. Give UID/GID 65532 access to the files; keep `bearer` and `server.key` mode 0600. Run `sudo docker compose --env-file compose.env -p hindsight-decision up -d`.
4. Probe the staged endpoint's `/health` from the cluster with the staged CA: anonymous must return 401 and bearer-authenticated must return 200. Send only a synthetic System One payload before cutover. Confirm the server logs show CUDA, not CPU. Never add a public DNS route, ingress, public port forward or TLS bypass.
5. After merge, verify ExternalSecret Ready, the Hindsight rollout ready, and a synthetic retain, recall and reflect with a successful GPU decision trace. Confirm OpenAI remains the writer. If the canary fails or latency/quality regresses, revert the HelmRelease first through GitOps. Then stop the Mole compose service if no longer needed. Renew the leaf before its 365-day expiration and restart the service to load the new leaf.

The matched synthetic canary used the same Hindsight release and `gpt-6-luna` through the isolated Codex proxy. The GPU path answered correctly in 4.67 s with one writer call and three traced GPU decisions; baseline answered correctly in 10.84 s with three writer calls. This one fixture does not establish broad accuracy or production OAuth latency.

## Guardrails and rotation

Binding to a private IP is not a client allowlist. TLS and the bearer protect inference, and the dedicated CA augments the API process's existing trust roots. Check active bank overrides for `mental_model_refresh_use_decision_model` and `mental_model_delta_use_decision_model` before cutover. Do not set either to `true` during the reflect pilot.

For bearer rotation, temporarily route reflect to the writer first, update Mole and Bitwarden, then verify the synced Secret and the authenticated endpoint before re-enabling the route. Restart both executors so they read the new bearer. For CA rotation, use a coordinated maintenance window with the same writer fallback; do not switch server and client trust independently while the route is active. Do not automate API restarts on Secret sync for this single replica.

## Concurrency

The single GPU worker serialises inference. A TLS sweep from the cluster sent 24 synthetic six-question requests at each concurrency and payload size.

| Input tokens | In flight | Median | Successful requests/s | HTTP 503s |
| --- | ---: | ---: | ---: | ---: |
| 765 | 1 | 80 ms | 12.34 | 0 |
| 765 | 2 | 154 ms | 12.93 | 0 |
| 765 | 4 | 308 ms | 12.76 | 0 |
| 765 | 8 | 338 ms | 12.17 | 17 |
| 2,493 | 1 | 263 ms | 3.80 | 0 |
| 2,493 | 2 | 519 ms | 3.85 | 0 |
| 2,493 | 4 | 1,040 ms | 3.84 | 0 |
| 2,493 | 8 | 1,052 ms | 3.82 | 17 |

Hindsight keeps one decision request in flight. Higher concurrency mostly moved waiting to the GPU service; at eight, Uvicorn's admission cap rejected bursts. Medians exclude rejected requests. Every successful response got the fixture's checked yes/no answer right; this is a performance test, not an accuracy benchmark.
