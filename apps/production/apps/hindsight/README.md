# Hindsight memory pilot

Hindsight runs on `http://hindsight-api.hindsight.svc.cluster.local:8888`.
Only Hermes pods in the `hermes` namespace and the private dashboard can reach the ClusterIP API. The
bearer key grants access to the service, not just one bank. There is no public
API route or MCP endpoint. Do not grant the shared key to untrusted profiles.

## Private dashboard

Use <https://hindsight.home.lewelly.com> from the private network.
Authelia requires 2FA for `jared` and denies all other users.
The dashboard proxies API requests server-side; the browser does not receive the API bearer key.

After reconciliation, check that a signed-out browser is challenged on both `/` and `/api/banks`,
`jared` can reach both after 2FA, and another signed-in user is denied on both.
Confirm the host is not publicly reachable and an unrelated pod cannot connect directly to either Hindsight service.
Do not include memory contents or credentials in test evidence.

For rollback, remove the dashboard route first and verify it is gone before removing the exact-host Authelia rules.
Removing the rules first would allow the broader wildcard policy to apply to any remaining route.

## Storage and inference

CNPG owns the application database, the `vector` extension, and the dedicated
`hindsight` login. Hindsight runs schema migrations as that login. The database
is covered by the shared PostgreSQL backup policy; see
[PostgreSQL restore](../../../../docs/postgres-restore.md). The chart cache PVC
holds downloadable embedding and reranking weights only. It is not memory and
is not backed up. Initial startup may need outbound access to Hugging Face.
Retrieval uses local CPU models: `hindsight-ai/hs-embed-1` for embeddings and `hindsight-ai/hs-rerank-1`
for reranking.
Extraction, consolidation, reflection and page refreshes use OpenAI `gpt-6-luna`
on the owner's personal ChatGPT plan, through Hindsight's `chatgpt` provider (OAuth, no API key).
Memory content leaves the cluster for OpenAI. When configured, reflect also sends selected evidence
and decision questions to the [private Mole GPU service](../../../../truenas/hindsight-decision/README.md).
Mole returns scores or yes/no decisions, not generated prose. OpenAI still writes the answer.
`HINDSIGHT_API_LLM_OUTPUT_LANGUAGE` makes every bank write facts, observations and answers in English,
translating non-English input.
The plan's usage limit is shared with Codex and other apps; when it is reached,
Hindsight defers retain and consolidation and retries later.

The OAuth credential lives in `/home/hindsight/.cache/chatgpt` on the model-cache PVC,
because refresh tokens rotate and the server must write them back.
That PVC is not backed up: if it is lost, sign in again.

### Sign in with ChatGPT

The server starts without a login, and recall works, but every LLM call fails until sign-in.
From a workstation with cluster-admin `kubectl` and a browser, run:

```bash
kubectl -n hindsight port-forward deploy/hindsight-api 1455:1455 >/dev/null & pf=$!; sleep 2; kubectl -n hindsight exec -it deploy/hindsight-api -- hindsight-admin chatgpt login --no-browser; kill $pf; kubectl -n hindsight rollout restart deploy/hindsight-api
```

Open the printed URL, approve the request including ChatGPT plan usage,
and let the redirect reach `127.0.0.1:1455` through the port-forward.
The restart loads the new session.
Check it with `kubectl -n hindsight exec deploy/hindsight-api -- hindsight-admin chatgpt status`,
which prints account, scopes and expiry but no token values.

### Changing the embedding model

Stored vectors belong to the model that wrote them, so a model change needs a re-embed.
When the new model has the same dimension as the old one, roll the API onto it first,
then re-embed every schema from inside the new pod:

```bash
kubectl -n hindsight exec deploy/hindsight-api -- hindsight-admin reembed --all-schemas
kubectl -n hindsight exec deploy/hindsight-api -- hindsight-admin reembed --all-schemas --finish
```

Recall compares new-model queries with old vectors until the first command finishes.
Both commands are resumable. Avoid other rollouts while they run.

A model with another dimension must go the other way round, because the API cannot start against vectors
of the wrong size. Run the first command in the old pod with the new model's
`HINDSIGHT_API_EMBEDDINGS_*` variables set on `kubectl exec`, roll the API onto the new model,
then run `--finish`.

## Rollout checks

1. Check the `hindsight` CNPG Database is applied and Flux reports the Hindsight
   HelmRelease ready. Verify an unauthenticated API call from Hermes returns 401.
2. Have an authorised operator inject the bearer key from the `hindsight-runtime`
   Secret into the test profile without disclosing it in logs or chat. Install the
   catalog plugin (`hermes plugins install hindsight`) and use
   `hermes memory setup` to select `local_external` and the internal URL above.
   Use a dedicated pilot bank and disable automatic retention. Do not change the
   production Hermes profile or import historical chats as part of this rollout.
3. Use synthetic facts to check explicit retain and recall from a fresh session;
   repeat after an API pod replacement and against an isolated database restore.
   Test corrections, conflicting facts and long turns before enabling automatic
   retention. Monitor the async queue, latency and ChatGPT plan usage.

The API allows four concurrent LLM requests. Prefer recall for interactive use:
reflection makes several LLM calls. Hermes can also send recalled content to its
configured chat provider. Only store content appropriate for both providers.

To roll back the pilot, disable the external memory provider on the test profile
before reverting the Hindsight app registration. Leave the database, login and
credentials in place unless database retirement is separately approved. If rotating
the database password, update both SOPS Secrets and roll the API so it reads the
new value. See the [Hermes integration guide](https://hindsight.vectorize.io/sdks/integrations/hermes).
