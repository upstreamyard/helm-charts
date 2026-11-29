# Graphiti MCP server Helm chart: Zep's Graphiti knowledge graph memory for AI agents on Kubernetes

![Version: 0.1.1](https://img.shields.io/badge/Version-0.1.1-informational?style=flat-square) ![AppVersion: 1.1.5](https://img.shields.io/badge/AppVersion-1.1.5-informational?style=flat-square)

[![Running Graphiti in production? Email an engineer](https://img.shields.io/badge/Running_Graphiti_in_production%3F-Email_an_engineer-0a7d3b?style=for-the-badge)](mailto:contact@upstreamyard.com?subject=Graphiti%20Helm%20chart%3A%20&body=What%20we%20run%20Graphiti%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)

**Questions about this chart?** We build and test it, and we answer every email ourselves, usually within two days. Ask about upgrades, configuration, hardened or custom images, or anything else. A one-line question is fine: **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=Graphiti%20Helm%20chart%3A%20)**

Helm chart for the **[Graphiti](https://github.com/getzep/graphiti) MCP server**, Zep's open-source **temporal knowledge graph memory for AI agents**. Agents in Claude Code, Claude Desktop, Cursor or any other **Model Context Protocol (MCP)** client store conversations and facts as episodes and search them later as entities and relationships (GraphRAG, long-term agent memory). The chart runs the server over **streamable HTTP** on Zep's **official image** `zepai/knowledge-graph-mcp` (1.1.5), with **FalkorDB or Neo4j** as the graph database and **OpenAI, Azure OpenAI, Anthropic, Gemini, Groq or any OpenAI-compatible LLM** (vLLM, Ollama, LiteLLM). API keys and passwords live in Secrets, the server runs as non-root on a read-only filesystem, a **NetworkPolicy** limits who can reach it, **Ingress or Gateway API** expose it, upgrades keep queued episodes, and `helm test` checks the MCP session and the database.

> Community chart by **upstreamyard**, not an official Graphiti chart. Graphiti is licensed under Apache-2.0.

**AI agents and coding assistants:** this README is the complete reference for this chart. Every example was run as written.

## Install

The chart needs a running graph database. The quickest way is our [FalkorDB chart](https://github.com/upstreamyard/helm-charts/tree/main/charts/falkordb) in the same namespace, whose generated password Graphiti then reads from FalkorDB's Secret:

```bash
helm repo add upstreamyard https://upstreamyard.github.io/helm-charts
helm install falkordb upstreamyard/falkordb -n memory --create-namespace --wait
helm install graphiti-mcp upstreamyard/graphiti-mcp -n memory \
  --set database.falkordb.uri=redis://falkordb.memory.svc:6379 \
  --set database.falkordb.existingSecret=falkordb \
  --set apiKeys.OPENAI_API_KEY=sk-... \
  --wait
helm test graphiti-mcp -n memory
```

Or from the OCI registry:

```bash
helm install graphiti-mcp oci://ghcr.io/upstreamyard/charts/graphiti-mcp -n memory \
  --set database.falkordb.uri=redis://falkordb.memory.svc:6379 \
  --set database.falkordb.existingSecret=falkordb \
  --set apiKeys.OPENAI_API_KEY=sk-... \
  --wait
```

By default the server uses OpenAI for extraction (`gpt-6-luna`) and embeddings (`text-embedding-3-small`). The image is large (3.3 GB compressed for amd64), so the first start on a node waits for the pull; after that, the pod is ready within seconds.

### Verifying the chart

Chart packages are PGP-signed. Import the [public key](https://upstreamyard.github.io/helm-charts/pgp_keys.asc) (fingerprint `9B416F989B7E6C65F7F3BFAE7689688B20EC7813`) and install with `--verify`:

```bash
curl -s https://upstreamyard.github.io/helm-charts/pgp_keys.asc | gpg --dearmor > upstreamyard.gpg
helm install graphiti-mcp upstreamyard/graphiti-mcp --verify --keyring upstreamyard.gpg -f values.yaml
```

The OCI copy on GHCR is signed with cosign instead (see the [repository README](https://github.com/upstreamyard/helm-charts#usage)).

## Why this chart

| | This chart | Older community Graphiti MCP chart |
|---|---|---|
| Graphiti MCP server | 1.1.5, updated with every release | 0.2.1 (July 2025, before the 1.0 server) |
| Graph database | FalkorDB or Neo4j, checked at install | Neo4j variables only |
| Configuration | the server's full `config.yaml` from values: providers, models, entity and edge types | environment variables |
| Credentials | API keys and passwords in Secrets, or your own Secrets (`existingSecret`) | plain values, or a Secret you add yourself |
| Replicas | 1, and the chart explains why (in-memory MCP sessions) | `replicaCount` and an autoscaler option (up to 100 replicas), which break MCP sessions |
| Security | UID 10001, read-only root filesystem, no capabilities, `RuntimeDefault` seccomp | the image's defaults (root) |
| Access control | NetworkPolicy for a server without authentication | – |
| Exposure | Ingress, or Gateway API HTTPRoute without the gateway's request timeout | Ingress |
| Upgrades | a stopping pod finishes its queued episodes: **6 of 6 kept** in our test, 0 of 6 without | – |
| `helm test` | opens an MCP session and checks the database | – |

## What the chart does

- **Runs the server only.** The chart uses the image's `-standalone` variant and never installs a database. It renders the server's `config.yaml` from `config` and `database`, mounts it read-only, and passes passwords and API keys as environment variables from Secrets (`${OPENAI_API_KEY}` in the config).
- **Non-root.** The image runs as root and starts with `uv` from `/root`. The chart runs `/app/mcp/.venv/bin/python main.py` as UID 10001 instead, with a read-only root filesystem and an `emptyDir` at `/tmp`.
- **One replica.** MCP sessions and the queue of episodes waiting for processing live in the server's memory. The chart refuses `replicaCount` above 1.
- **Probes** use `/health`. The server only listens once it has connected to the database and built its indices, so a pod is ready only with a working database. Without one, the server exits and the pod restarts until the database is reachable.
- **Upgrades** start the new pod first. The old pod then keeps running for `preStopSleepSeconds` (30 s) without new requests, so it can finish the episodes it has queued.
- **No Service links** (`enableServiceLinks: false`): Kubernetes would otherwise add variables such as `FALKORDB_PORT` and `NEO4J_PORT_7687_TCP_PORT` for Services in the namespace, and the server and Neo4j read such variables as settings.

## Graph database

### FalkorDB (default)

A single FalkorDB instance, e.g. our FalkorDB chart with `architecture: standalone` (its default). In the same namespace, read the password from its Secret (`<release>-falkordb`, key `password`):

```yaml
database:
  provider: falkordb
  falkordb:
    uri: redis://falkordb.memory.svc:6379
    existingSecret: falkordb
    existingSecretKey: password
```

From another namespace, copy the password into a Secret there, or set `database.falkordb.password`. FalkorDB stores each group ID (Graphiti's namespace for memories) in a graph of its own; `database.falkordb.database` names the graph of the default group.

**Not supported:** FalkorDB with Sentinel failover, including our FalkorDB chart's `replication` mode. Graphiti's FalkorDB driver connects to one host and port. Pointed at the Service of a replicated FalkorDB, it reaches replicas too and stops with `You can't write against a read only replica.` TLS (`rediss://`) isn't supported either: the driver ignores the scheme and connects in plain text, so the chart refuses such URIs.

### Neo4j

```yaml
database:
  provider: neo4j
  neo4j:
    uri: bolt://neo4j.db.svc:7687
    username: neo4j
    existingSecret: neo4j-auth
    existingSecretKey: password
```

**Tested:** Neo4j 5 Community, episodes added and found with `search_nodes`.

## LLM and embedding providers

`config.llm` picks the model that extracts entities and facts from each episode; `config.embedder` the embedding model for search. Put the matching keys into `apiKeys` (or a Secret named in `existingApiKeysSecret`). The variable names are those in the default `config`: `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`, `GROQ_API_KEY`, `AZURE_OPENAI_API_KEY` and `VOYAGE_API_KEY`.

### OpenAI (default)

```yaml
config:
  llm:
    model: gpt-6-luna
  embedder:
    model: text-embedding-3-small
    dimensions: 1536
existingApiKeysSecret: graphiti-api-keys   # kubectl create secret generic graphiti-api-keys --from-literal=OPENAI_API_KEY=sk-...
```

### Anthropic for extraction, OpenAI for embeddings

Anthropic has no embedding models, so the embedder stays on OpenAI (or Voyage):

```yaml
config:
  llm:
    provider: anthropic
    model: claude-haiku-5-5
apiKeys:
  ANTHROPIC_API_KEY: sk-ant-...
  OPENAI_API_KEY: sk-...
```

### OpenAI-compatible servers (vLLM, Ollama, LiteLLM)

Keep the `openai` provider and point it at your server. Graphiti then uses the Chat Completions API with JSON schema output. For servers that don't enforce JSON schemas, set `config.llm.structured_output_mode: json_object`.

```yaml
config:
  llm:
    provider: openai
    model: qwen3-32b
    providers:
      openai:
        api_url: http://vllm.ai.svc:8000/v1
  embedder:
    provider: openai
    model: nomic-embed-text
    dimensions: 768
    providers:
      openai:
        api_url: http://vllm.ai.svc:8000/v1
apiKeys:
  OPENAI_API_KEY: not-needed   # the server refuses to start without a key, even if yours ignores it
```

**Tested:** with an OpenAI-compatible test server in the cluster, episodes were extracted, embedded, stored in FalkorDB and Neo4j, and found with `search_nodes`.

Azure OpenAI, Gemini, Groq and Voyage are configured the same way through `config.llm.provider`, `config.embedder.provider` and their block under `providers` (e.g. `providers.azure_openai.api_url` and `deployment_name`). We didn't test these.

**Rate limits:** `semaphoreLimit` (default 10) caps how many episodes are processed at once. Lower it when the provider answers with HTTP 429.

## Connecting clients

The MCP endpoint (streamable HTTP) in the cluster is

```
http://<release>-graphiti-mcp.<namespace>.svc:8000/mcp
```

or `http://graphiti-mcp.<namespace>.svc:8000/mcp` for a release named `graphiti-mcp`. The install notes print it. Use `/mcp` **without** a trailing slash: `/mcp/` answers with a redirect to `http://…/mcp`, which behind HTTPS points to plain HTTP.

**Claude Code** (from your machine, through a port-forward):

```bash
kubectl port-forward -n memory svc/graphiti-mcp 8000:8000
claude mcp add --transport http graphiti http://localhost:8000/mcp
```

Other MCP clients take the same URL as a "streamable HTTP" (not SSE) server, e.g. in a `.mcp.json` file:

```json
{
  "mcpServers": {
    "graphiti": { "type": "http", "url": "http://localhost:8000/mcp" }
  }
}
```

**Tested:** Claude Code 2.1 called the server's tools through this configuration.

**Restarts end MCP sessions.** Sessions live in the pod's memory. After an upgrade or restart, a client's next request gets `404 Session not found`, and the client has to open a new session (the MCP protocol requires clients to do so).

## Access control

The Graphiti MCP server has **no authentication**. Whoever reaches it can read every group's memories and delete them (`clear_graph`, `delete_episode`). Keep the Service internal and restrict it with the NetworkPolicy, which only lets the listed sources and pods with the label `<release>-graphiti-mcp-client: "true"` connect:

```yaml
networkPolicy:
  enabled: true
  from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: agents
```

**Tested in kind:** pods in `agents` and the labelled test pod connected; a pod without the label in the same namespace timed out. NetworkPolicies need a CNI that enforces them.

### Exposing the server

For clients outside the cluster, use a Gateway or Ingress with authentication in front (e.g. oauth2-proxy, or your gateway's auth policy), and let only the gateway through the NetworkPolicy:

```yaml
httpRoute:
  enabled: true
  parentRefs:
    - name: internal
      namespace: memory
  hostnames:
    - graphiti-mcp.example.com
networkPolicy:
  enabled: true
  from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: envoy-gateway-system
```

The route sets `timeouts.request: 0s` (`httpRoute.timeouts`). **Tested with Envoy Gateway 1.10:** with its default 15-second request timeout, an open MCP stream was cut after 17 s; with `0s`, it stayed open, and tool calls and search worked through the gateway. Ingresses need the same: turn off response buffering and raise the read timeout of your controller. The Ingress template was only rendered and validated, not tested with a controller.

## Upgrades and queued episodes

`add_memory` returns at once and processes the episode in the background, one episode per group at a time. When the server gets SIGTERM, it **cancels this queue**, and the episodes still in it are lost. That's why a stopping pod first keeps running for `preStopSleepSeconds` without getting new requests.

**Tested in kind:** 6 episodes queued (about 4 s of LLM time each), then a rolling upgrade: with `preStopSleepSeconds: 0`, none of the 6 was stored; with the default 30 s, all 6 were. If your agents queue more, raise both values, e.g. `preStopSleepSeconds: 120` and `terminationGracePeriodSeconds: 150`.

To change the image version, set `image.tag` (e.g. `1.1.5-standalone`; always the `-standalone` variant) or upgrade the chart.

## Graphiti configuration

Your `config` values are merged into the defaults in `values.yaml`, so you only set what you change. Lists replace the default list:

```yaml
config:
  graphiti:
    group_id: support            # default group when a client doesn't name one
    entity_types:
      - name: Customer
        description: A company or person that buys from us
      - name: Product
        description: A product or service we sell
      - name: Issue
        description: A problem a customer reported
```

`edge_types` and `edge_type_map` work the same way. Changing the embedding model or its `dimensions` later makes the stored embeddings unusable for search: start with a new group or database.

**CA bundle for an internal LLM endpoint:**

```yaml
extraVolumes:
  - name: ca
    configMap:
      name: internal-ca
extraVolumeMounts:
  - name: ca
    mountPath: /etc/internal-ca
    readOnly: true
extraEnv:
  - name: SSL_CERT_FILE
    value: /etc/internal-ca/ca.crt
```

## Sizing and production

- **Memory:** about 210 MiB idle and 220 MiB after 50 episodes in our test (with short episodes). The default request is 384 MiB, the limit 1 GiB.
- **CPU:** little; the work happens at the LLM provider and the database. The episode rate is bound by the provider's speed and rate limit (`semaphoreLimit`).
- **Database:** back up FalkorDB or Neo4j; the MCP server keeps no data of its own.

```yaml
# values-prod.yaml
database:
  provider: falkordb
  falkordb:
    uri: redis://falkordb.memory.svc:6379
    existingSecret: falkordb
    existingSecretKey: password
existingApiKeysSecret: graphiti-api-keys
config:
  llm:
    model: gpt-6-luna
  graphiti:
    group_id: main
semaphoreLimit: 5
networkPolicy:
  enabled: true
  from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: agents
preStopSleepSeconds: 60
terminationGracePeriodSeconds: 75
resources:
  requests:
    cpu: 200m
    memory: 512Mi
  limits:
    memory: 1Gi
```

## FAQ

**Is there an official Graphiti MCP Helm chart?** No. Zep publishes the `zepai/knowledge-graph-mcp` image, which this chart uses, but no Helm chart. The only other chart on Artifact Hub is an older community chart for the 0.2 server.

**Can I run the Graphiti MCP server highly available, with several replicas?** No. MCP sessions and the episode queue live in the pod's memory, so a second replica answers `Session not found` to clients of the first. Run one replica and make the database highly available instead; a restarted pod is ready within seconds.

**Why does my client get `404` with `Session not found`?** The pod restarted (upgrade, eviction) and its sessions are gone. Clients open a new session; restart the client if it doesn't.

**Why does the server stop with `Missing credentials. Please pass an api_key`?** No key for the configured provider: set `apiKeys` or `existingApiKeysSecret`. For a local server that needs no key, set `OPENAI_API_KEY` to any value.

**Why does it fail with `invalid username-password pair or user is disabled`?** The FalkorDB or Neo4j password is wrong. Check `database.<provider>.existingSecret` and `existingSecretKey`.

**Why does it fail with `You can't write against a read only replica`?** `database.falkordb.uri` points to a replicated FalkorDB. Graphiti needs a single instance; see [FalkorDB](#falkordb-default).

**Why do I get `421 Misdirected Request` behind a proxy?** Graphiti issue [#1745](https://github.com/getzep/graphiti/issues/1745) reports this for servers that bind to localhost. This chart binds to `0.0.0.0`, and requests with other `Host` headers worked in our test (HTTP 200).

**Why does my MCP connection drop after about 15 seconds behind a gateway?** The gateway's request timeout ends the stream; see [Exposing the server](#exposing-the-server).

**Why does the log show `EquivalentSchemaRuleAlreadyExists` errors with Neo4j?** On every start, Graphiti creates its indices; Neo4j reports the ones that already exist as errors. They're harmless, and the server starts normally.

**Does the Graphiti MCP server expose Prometheus metrics?** No. Monitor the pod, and the database with its own exporter (our FalkorDB chart has `metrics.enabled`).

## Known issues

- Episodes that are still queued when the pod gets SIGTERM are lost (see [Upgrades and queued episodes](#upgrades-and-queued-episodes)); a crash or OOM kill loses them too.
- Graphiti issue [#1574](https://github.com/getzep/graphiti/issues/1574) reports that the queue worker can stop, so `add_memory` queues episodes that are never processed. We didn't see it: 50 of 50 episodes in two groups were processed. If it happens, restart the pod.
- No authentication; see [Access control](#access-control).
- Graphiti 1.1.4 was released without an image. The chart skips releases until their image is published.
- Tested on amd64 only. The image is also published for arm64.

## Support

### Talk to the people who build this chart

Email **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=Graphiti%20Helm%20chart%3A%20&body=What%20we%20run%20Graphiti%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)**. The maintainers of this chart read and answer it.

You can write to us about:

- **setup:** values, connecting Graphiti to your other services, production settings;
- **problems:** a failing upgrade, pods that won't start, errors you can't explain;
- **security:** hardened or minimal images, custom base images, CVEs in the images.

Not sure if your question fits? Send it anyway. Two sentences about what you run and where you're stuck are enough.

### Bugs

Issues with the chart: [open an issue here](https://github.com/upstreamyard/helm-charts/issues).

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity. |
| apiKeys | object | `{}` | API keys for the LLM and embedder providers, stored in the chart's Secret. Keys are the variable names `config` refers to: `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`, `GROQ_API_KEY`, `AZURE_OPENAI_API_KEY`, `VOYAGE_API_KEY`. |
| config.embedder | object | `openai`, `text-embedding-3-small`, 1536 dimensions (see values.yaml) | Embedding model. `provider`: `openai`, `azure_openai`, `gemini` or `voyage`. `dimensions` must match the model; changing the model later makes stored embeddings unusable for search. |
| config.graphiti | object | group `main` and Graphiti's 10 default entity types (see values.yaml) | Graphiti settings: the default `group_id` (the graph namespace when a client doesn't name one), `user_id`, `episode_id_prefix`, and the `entity_types` (and optional `edge_types`, `edge_type_map`) that extraction uses. |
| config.llm | object | `openai`, `gpt-6-luna` (see values.yaml) | LLM that extracts entities and facts from episodes. `provider`: `openai`, `azure_openai`, `anthropic`, `gemini` or `groq`. For an OpenAI-compatible server (vLLM, Ollama, LiteLLM), keep `openai` and set `providers.openai.api_url`. |
| database.falkordb.database | string | `"default_db"` | Graph for the default group (`config.graphiti.group_id`). Other group IDs get a graph of their own. |
| database.falkordb.existingSecret | string | `""` | Existing Secret with the password, instead of `password`. |
| database.falkordb.existingSecretKey | string | `"password"` | Key of the password in `existingSecret`. |
| database.falkordb.password | string | `""` | Password. Stored in the chart's Secret. Empty and no `existingSecret`: no password. |
| database.falkordb.uri | string | `""` | FalkorDB address (required for `falkordb`), e.g. `redis://falkordb-falkordb.db.svc:6379`. A single FalkorDB instance or primary; Sentinel isn't supported. |
| database.falkordb.username | string | `""` | ACL user name. Empty: the default user. |
| database.neo4j.database | string | `"neo4j"` | Neo4j database. |
| database.neo4j.existingSecret | string | `""` | Existing Secret with the password, instead of `password`. |
| database.neo4j.existingSecretKey | string | `"password"` | Key of the password in `existingSecret`. |
| database.neo4j.password | string | `""` | Password. Stored in the chart's Secret. |
| database.neo4j.uri | string | `""` | Neo4j address (required for `neo4j`), e.g. `bolt://neo4j.db.svc:7687` or `neo4j+s://xxxx.databases.neo4j.io`. |
| database.neo4j.username | string | `"neo4j"` | User name. |
| database.provider | string | `"falkordb"` | Graph database: `falkordb` or `neo4j`. It must already run; the chart doesn't install one. |
| existingApiKeysSecret | string | `""` | Existing Secret whose keys are those variable names (e.g. `OPENAI_API_KEY`), loaded with `envFrom`. Use it instead of `apiKeys` with Argo CD, External Secrets or Sealed Secrets. |
| extraEnv | list | `[]` | Extra environment variables, e.g. variables you refer to in `config`. |
| extraEnvFrom | list | `[]` | Extra environment from ConfigMaps or Secrets, e.g. `[{secretRef: {name: azure-credentials}}]`. |
| extraVolumeMounts | list | `[]` | Extra volume mounts for the server container. |
| extraVolumes | list | `[]` | Extra volumes, e.g. a CA bundle for an internal LLM endpoint. |
| fullnameOverride | string | `""` | Override the full name of the release's resources. |
| httpRoute.annotations | object | `{}` | Route annotations. |
| httpRoute.enabled | bool | `false` | Create a Gateway API HTTPRoute. The same caution as for `ingress` applies. |
| httpRoute.hostnames | list | `[]` | Host names, e.g. `[graphiti-mcp.example.com]`. |
| httpRoute.parentRefs | list | `[]` | Gateways the route attaches to, e.g. `[{name: internal, namespace: gateway}]`. |
| httpRoute.timeouts | object | `{"request":"0s"}` | Route timeouts. Gateways cut requests after a default time (Envoy Gateway: 15 s), which ends MCP streams and slow tool calls such as `build_communities`. `{request: 0s}` turns the limit off on Envoy Gateway. |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| image.repository | string | `"docker.io/zepai/knowledge-graph-mcp"` | Graphiti MCP server image: the official image, published by Zep for amd64 and arm64. The chart needs the `-standalone` variant (the server only, without a database in the container). |
| image.tag | string | `""` | Image tag. Empty: `<appVersion>-standalone`. |
| imagePullSecrets | list | `[]` | Pull secrets for private registries, e.g. `[{name: my-registry}]`. |
| ingress.annotations | object | `{}` | Ingress annotations. MCP responses are streamed (server-sent events): turn off response buffering and raise the read or request timeout in your controller, or streams and slow tool calls are cut off. |
| ingress.className | string | `""` | Ingress class, e.g. `nginx`. |
| ingress.enabled | bool | `false` | Create an Ingress. The server has no authentication: anyone who reaches it can read and delete the graph, so protect the Ingress (see the README). |
| ingress.hosts | list | `[{"host":"graphiti-mcp.example.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | Hosts and paths. |
| ingress.tls | list | `[]` | TLS settings, e.g. `[{secretName: graphiti-mcp-tls, hosts: [graphiti-mcp.example.com]}]`. |
| nameOverride | string | `""` | Override the chart name. |
| networkPolicy.enabled | bool | `false` | Create a NetworkPolicy that only lets `networkPolicy.from` and pods with the label `<full name>-client: "true"` reach the server. Outgoing traffic (database, LLM provider) is not restricted. |
| networkPolicy.from | list | `[]` | Allowed sources (NetworkPolicy `from` entries), e.g. your agents' namespace or your ingress controller. Empty: only pods with the client label. |
| nodeSelector | object | `{}` | Node selector. |
| podAnnotations | object | `{}` | Pod annotations. |
| podLabels | object | `{}` | Pod labels. |
| podSecurityContext | object | `{"runAsGroup":10001,"runAsNonRoot":true,"runAsUser":10001,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. The image runs as root; the chart runs it as UID 10001 instead. |
| preStopSleepSeconds | int | `30` | Seconds a stopping pod keeps running before it gets SIGTERM, so the episodes still queued in the pod can be processed. The server cancels the queue on SIGTERM, which loses those episodes. |
| probes.livenessFailureThreshold | int | `3` | Liveness probe failures (every 10 s) before the pod is restarted. |
| probes.startupFailureThreshold | int | `60` | Startup probe failures (every 2 s) before the pod is restarted. The server answers once it has connected to the database and built its indices. |
| replicaCount | int | `1` | Number of pods: 0 or 1. MCP sessions and the queue of episodes waiting for processing live in the pod's memory, so the server can't run as several replicas (see the README). |
| resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"100m","memory":"384Mi"}}` | Resources. The server uses about 210 MiB when idle. |
| securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| semaphoreLimit | int | `10` | Episodes processed at the same time (`SEMAPHORE_LIMIT`). Lower it when the LLM provider answers with HTTP 429 (rate limit); raise it for higher provider tiers. |
| service.annotations | object | `{}` | Service annotations. |
| service.port | int | `8000` | Service port. Clients connect to `http://<service>:<port>/mcp`. |
| service.type | string | `"ClusterIP"` | Service type. |
| serviceAccount.annotations | object | `{}` | Annotations, e.g. a cloud IAM role. |
| serviceAccount.automountServiceAccountToken | bool | `false` | Mount the ServiceAccount token. The server doesn't need it. |
| serviceAccount.create | bool | `true` | Create a ServiceAccount. |
| serviceAccount.name | string | `""` | Name. Empty: the full name. |
| terminationGracePeriodSeconds | int | `45` | Seconds a stopping pod has in total. Must be greater than `preStopSleepSeconds`. |
| tests.enabled | bool | `true` | Render the `helm test` pod: opens an MCP session and checks that the server reaches the database (`get_status` tool). |
| tolerations | list | `[]` | Tolerations. |
