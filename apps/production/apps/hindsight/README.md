# Hindsight memory pilot

Hindsight runs on `http://hindsight-api.hindsight.svc.cluster.local:8888`.
Only Hermes pods in the `hermes` namespace can reach the ClusterIP API. The
bearer key grants access to the service, not just one bank. There is no public
route, UI, or MCP endpoint. Do not grant the shared key to untrusted profiles.

CNPG owns the application database, the `vector` extension, and the dedicated
`hindsight` login. Hindsight runs schema migrations as that login. The database
is covered by the shared PostgreSQL backup policy; see
[PostgreSQL restore](../../../../docs/postgres-restore.md). The chart cache PVC
holds downloadable embedding and reranking weights only. It is not memory and
is not backed up. Initial startup may need outbound access to Hugging Face;
inference uses mole's Ollama, and retrieval uses local CPU models.

## Rollout checks

Follow the [Hermes pilot runbook](hermes-pilot.md) for the profile settings,
benchmark, and seed review before enabling automatic memory.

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
   retention. Monitor the async queue and latency while Ollama serves other work.

The API uses the installed Gemma 4 E4B model with an 8K context and one concurrent
LLM request. Prefer recall for interactive use: reflection makes several slower
LLM calls. Even with local memory inference, Hermes can send recalled content to
its configured chat provider. Only store content appropriate for that provider.

To roll back the pilot, disable the external memory provider on the test profile
before reverting the Hindsight app registration. Leave the database, login and
credentials in place unless database retirement is separately approved. If rotating
the database password, update both SOPS Secrets and roll the API so it reads the
new value. See the [Hermes integration guide](https://hindsight.vectorize.io/sdks/integrations/hermes).
