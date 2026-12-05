# Hermes Hindsight pilot and performance gates

Keep the default profile on built-in memory. This pilot is opt-in, has no
historical import or automatic writes, and uses the existing in-cluster server.
The service bearer key grants access to all its banks; a separate pilot bank is
not an authorisation boundary. Limit the key to an authorised pilot operator.

## Configure one pilot profile

1. Create or choose a private profile (`hermes profile create hindsightpilot
   --no-credentials --no-alias` creates an empty starting point). Do not clone chat
   history or pair messaging channels. Choose or provision an approved chat model
   separately. Keep the same model for both sides of the latency comparison.
2. On the Hermes gateway, install the vetted catalog Hindsight provider in that
   profile with `hermes -p hindsightpilot plugins install hindsight`. Confirm
   the intended catalog pin (reviewed: `0aca9f80ec87237756c445ac27bf9e5affdc67fe`,
   v2.0.0). Decline immediate activation until you have applied the settings below.
   Use Hermes's package manager, not `pip` in the image venv.
3. Run `hermes -p hindsightpilot memory setup hindsight`. Choose `local_external`
   and `http://hindsight-api.hindsight.svc.cluster.local:8888`. An authorised operator
   supplies the existing Hindsight bearer credential through the masked setup prompt
   or a profile-scoped secret source as `HINDSIGHT_API_KEY`. Do not put it in Git,
   a CLI argument, a JSON config, a benchmark log, or a chat.
4. Before opening a chat, set the fields in
   [hermes-pilot.example.json](hermes-pilot.example.json) in the pilot profile's
   `hindsight/config.json`. The example includes no key. Verify `auto_recall`,
   `auto_retain` and `mirror_builtin_memory` are all false. `hermes -p hindsightpilot
   memory status` should show Hindsight; the default profile should still show no
   external provider. If dependencies do not load, inspect Hermes PM's selected
   environment rather than falling back to embedded Hindsight.
5. In a fresh pilot chat explicitly retain one synthetic fact, then recall it in
   another fresh chat. Repeat after a planned Hermes restart. Separately verify
   retrieval after Hindsight pod replacement and from an isolated CNPG restore;
   do not deliberately restart production components just to exercise the pilot.

## Measure before enabling auto-recall

Use the [benchmark script](../../../../scripts/hindsight-benchmark.py). An
operator authorised to exec into the API pod can run it on loopback without
copying the bearer key out of the pod. Run from the checkout:

```sh
kubectl -n hindsight exec -i deploy/hindsight-api -c api -- sh -c '
  export HINDSIGHT_API_URL=http://127.0.0.1:8888
  export HINDSIGHT_API_KEY="$HINDSIGHT_API_TENANT_API_KEY"
  export HINDSIGHT_BENCH_OLLAMA_URL=http://ollama-mole-raw.ollama-mole.svc.cluster.local:11434
  exec python -
' < scripts/hindsight-benchmark.py
```

This writes only to a randomly named `hermes-bench-*` bank and leaves it in
place for inspection. Delete only that bank through the API after review if
cleanup is required. The loopback measurement excludes Hermes-to-service network
time; the separate pilot chat comparison is still required.

Record the API version, model and quantisation, effective context, client location,
concurrency, the test window and other concurrent Ollama traffic. Use a fresh
synthetic bank for test data. Keep one generative request at a time. Measure:

- API health and unauthenticated rejection; authenticated retain latency, recall
  latency, reflect latency, correctness, and token usage when returned. Measure
  calls separately, because extract and reflect use Ollama, but ordinary recall
  uses CPU embeddings, SQL/vector queries and CPU reranking.
- GPU VRAM total, used and utilisation from the mole exporter (`/metrics` on
  `ollama-mole.ollama-mole.svc.cluster.local:9400`), and model VRAM/context from
  Ollama `/api/ps`. Sample during the test as well as before/after; snapshots of
  model residency are not peak GPU utilisation or proof of isolation from other
  Ollama users. Do not evict or pull a model for the benchmark.
- Hermes overhead separately: compare matched fresh sessions with no provider
  versus pilot plus auto-recall, alternating samples with the same chat model,
  prompt set, and tool permissions. Include the first turn and a follow-up, and
  record time to first visible answer, total time, and recalled fact correctness.
  Async prefetch can inject on the next turn; count late or missed recall rather
  than treating it as a zero-latency hit. Enable auto-recall only on the pilot,
  retain stays off, and the recall budget starts at 512 emitted tokens.
- For each small run report individual results, median, max and sample count;
  repeat under ordinary load before reporting tail percentiles. Note contention,
  errors, saturation, spill or retries separately. A disposable benchmark with
  embedded PostgreSQL measures the Ollama path but is not a production API or
  Desktop latency measurement.

Initial pilot gates: every synthetic check must pass; no context overflow or
unbounded queue; normal chat must not depend on reflect; require at least one
successful live authenticated run. As a starting budget, aim for less than 500 ms
median direct recall and less than one second added median first-response time in
Hermes. Keep one Ollama inference slot and disable automatic retention until an
idle-window test proves extraction does not interfere with other local requests.

## Review seed data separately

Use confirmed decisions from `home-infra`, stable approved preferences from built-in
memory, and reviewed summaries from selected sessions. Leave the original sources in
place. Use one manifest entry per source unit: stable document ID, source reference
and revision, content hash, date if meaningful, tags, and reviewed text. Review tests
should include a correction, a contradiction, and a question whose answer must be
absent. Do not put this manifest or any personal data in the public infra repo.

Use `document_id` for provenance and an async `operation_id` where retry safety is
needed. Import small batches in an idle window and wait for operations to complete
before progressing. Verify recall against the reviewed answers; preserve a mapping
of IDs for removal if a batch is wrong. Keep raw chat, passwords, tool traces,
private customer material, and unreviewed notes out. Retrieved text can still flow
to the configured chat model, even with local memory inference.

Roll back by turning the pilot provider off with
`hermes -p hindsightpilot memory off`. Do not remove the database, profile data or
bank merely to turn the feature off.
