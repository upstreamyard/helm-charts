# Aegra Helm chart

![Version: 0.1.13](https://img.shields.io/badge/Version-0.1.13-informational?style=flat-square) ![AppVersion: 0.13.2](https://img.shields.io/badge/AppVersion-0.13.2-informational?style=flat-square)

[![Running Aegra in production? Email an engineer](https://img.shields.io/badge/Running_Aegra_in_production%3F-Email_an_engineer-0a7d3b?style=for-the-badge)](mailto:contact@upstreamyard.com?subject=Aegra%20Helm%20chart%3A%20&body=What%20we%20run%20Aegra%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)

**Questions about this chart?** We build and test it, and we answer every email ourselves, usually within two days. Ask about upgrades, configuration, hardened or custom images, or anything else. A one-line question is fine: **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=Aegra%20Helm%20chart%3A%20)**

Helm chart for [Aegra](https://github.com/aegra/aegra), the open-source, self-hosted alternative to LangGraph Platform. It uses the [`upstreamyard/aegra`](https://github.com/upstreamyard/aegra) image.

> Community chart by **upstreamyard**, not an official Aegra chart. Aegra is © its authors, licensed under Apache-2.0.

## Install

```bash
helm repo add upstreamyard https://upstreamyard.github.io/helm-charts
helm install aegra upstreamyard/aegra \
  --set database.url='postgresql://user:password@your-postgres:5432/aegra'
```

Or from the OCI registry:

```bash
helm install aegra oci://ghcr.io/upstreamyard/charts/aegra \
  --set database.url='postgresql://user:password@your-postgres:5432/aegra'
```

### Verifying the chart

Chart packages from version 0.1.1 are PGP-signed. Import the [public key](https://upstreamyard.github.io/helm-charts/pgp_keys.asc) (fingerprint `9B416F989B7E6C65F7F3BFAE7689688B20EC7813`) and install with `--verify`:

```bash
curl -s https://upstreamyard.github.io/helm-charts/pgp_keys.asc | gpg --dearmor > upstreamyard.gpg
helm install aegra upstreamyard/aegra --verify --keyring upstreamyard.gpg --set database.url='...'
```

The OCI copy on GHCR is signed with cosign instead (see the [repository README](https://github.com/upstreamyard/helm-charts#usage)).

## Requirements

- **PostgreSQL with the pgvector extension** (required, per [Aegra's docs](https://github.com/aegra/aegra/blob/main/docs/installation.mdx)). The `pgvector/pgvector:pg18` image is Postgres 18 with pgvector included; managed services (RDS, Cloud SQL, Azure) support it too. This chart does not deploy a database.
- **Redis** only when `replicaCount` is greater than 1.

## What the chart does

- **Migrations:** before every install and upgrade, a Job runs `aegra db upgrade`, and the pods start with `RUN_MIGRATIONS_ON_STARTUP=false`, as Aegra recommends for Kubernetes. Set `migrations.enabled=false` to let a single pod migrate on startup instead.
- **Probes:** `/live` for startup and liveness, `/ready` for readiness.
- **Several replicas:** setting `redis.url` (or `redis.existingSecret`) turns on `REDIS_BROKER_ENABLED`. Installing with more than one replica and no Redis fails with an error.
- **Graceful shutdown:** `terminationGracePeriodSeconds: 35`, a few seconds above Aegra's `WORKER_DRAIN_TIMEOUT` (30).
- **Security:** runs as non-root UID 10001, drops all capabilities, and doesn't mount a ServiceAccount token.

## Running your own agents

Out of the box the chart serves the example agents bundled in the image, with **no authentication**. For real use you bring your own `aegra.json`, agent code and auth handler. The chart can't mount files yet, so you ship them in your own image built on top of `upstreamyard/aegra`:

```
my-agents/
├── aegra.json      # {"graphs": {"agent": "./graph.py:graph"}, "auth": {"path": "./my_auth.py:auth"}}
├── graph.py
└── my_auth.py
```

```dockerfile
FROM upstreamyard/aegra:0.10
USER root
RUN pip install --no-cache-dir simple-salesforce   # only if your code needs extra packages
USER 10001:10001
COPY my-agents/ /app/agents/
ENV AEGRA_CONFIG=/app/agents/aegra.json
```

Keep the folder under `/app`: `aegra serve` ignores an `AEGRA_CONFIG` outside its working directory `/app` and silently falls back to the bundled examples. Then push the image to your registry and point the chart at it. More detail is in the [image docs](https://github.com/upstreamyard/aegra#running-your-own-agents).

**Authentication** is on when your `aegra.json` has an `"auth"` entry pointing to a handler (see [Aegra's authentication guide](https://github.com/aegra/aegra/blob/main/docs/guides/authentication.mdx)). In Aegra 0.10.8 the `AUTH_TYPE` environment variable does not change this.

**Credentials** for your agents (LLM keys, Salesforce, Teams, …) go into a Kubernetes Secret and reach the pods as environment variables through `extraEnvFrom`, never into the image.

## Production example

```yaml
# values-prod.yaml
image:
  repository: registry.example.com/my-agents   # your image built FROM upstreamyard/aegra
  tag: "1.0"
replicaCount: 3
database:
  existingSecret: aegra-db          # key: database-url
redis:
  existingSecret: aegra-redis       # key: redis-url
extraEnvFrom:
  - secretRef:
      name: agent-credentials       # e.g. OPENAI_API_KEY, SALESFORCE_TOKEN
```

## Known issue: first install with several replicas

On the very first install against an empty database, all pods create LangGraph's internal tables at the same moment, and one may fail and get restarted by the startup probe (about 1–2 minutes). It recovers on its own, and later upgrades are not affected. To avoid it, do the first install with `replicaCount: 1` and scale up afterwards.

## Support

### Talk to the people who build this chart

Email **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=Aegra%20Helm%20chart%3A%20&body=What%20we%20run%20Aegra%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)**. The maintainers of this chart read and answer it.

You can write to us about:

- **setup:** values, connecting Aegra to your other services, production settings;
- **problems:** a failing upgrade, pods that won't start, errors you can't explain;
- **security:** hardened or minimal images, custom base images, CVEs in the images.

Not sure if your question fits? Send it anyway. Two sentences about what you run and where you're stuck are enough.

### Bugs

Issues with the chart: [open an issue here](https://github.com/upstreamyard/helm-charts/issues).

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity. |
| database.existingSecret | string | `""` | Name of an existing Secret that holds the connection string (recommended for production). |
| database.existingSecretKey | string | `"database-url"` | Key in `existingSecret` that holds the connection string. |
| database.url | string | `""` | Connection string `postgresql://user:password@host:5432/db`. URL-encode special characters in the password. Stored in a Secret created by this chart. Ignored when `existingSecret` is set. |
| extraEnv | list | `[]` | Extra environment variables for Aegra, e.g. `ENV_MODE`, `LOG_LEVEL`, OTEL settings. See https://github.com/aegra/aegra/blob/main/.env.example |
| extraEnvFrom | list | `[]` | Extra environment variables from Secrets or ConfigMaps, e.g. a Secret with LLM keys or credentials your agents use. |
| fullnameOverride | string | `""` | Override the full resource name. |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| image.repository | string | `"upstreamyard/aegra"` | Image repository. To serve your own agents, use your own image built `FROM upstreamyard/aegra` (see "Running your own agents"). |
| image.tag | string | `""` | Image tag. Defaults to the chart's appVersion. |
| imagePullSecrets | list | `[]` | Secrets for pulling from a private registry. |
| ingress.annotations | object | `{}` | Ingress annotations. |
| ingress.className | string | `""` | Ingress class name. |
| ingress.enabled | bool | `false` | Create an Ingress. |
| ingress.hosts | list | `[{"host":"aegra.example.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | Ingress hosts and paths. |
| ingress.tls | list | `[]` | Ingress TLS configuration. |
| livenessProbe | object | `{"httpGet":{"path":"/live","port":"http"},"periodSeconds":10}` | Liveness probe on `/live`, as in Aegra's docs. |
| migrations.activeDeadlineSeconds | int | `600` | Maximum runtime of the migration Job in seconds. |
| migrations.backoffLimit | int | `3` | Retries of the migration Job before the install/upgrade fails. |
| migrations.enabled | bool | `true` | Run `aegra db upgrade` in a Job before every install and upgrade (Helm hook), and disable migrations on pod startup. This is the approach Aegra's docs recommend for Kubernetes. If false, each pod migrates on startup, which is fine for a single replica. |
| migrations.resources | object | `{}` | Resources for the migration Job. |
| nameOverride | string | `""` | Override the chart name in resource names. |
| nodeSelector | object | `{}` | Node selector. |
| podAnnotations | object | `{}` | Extra pod annotations. |
| podLabels | object | `{}` | Extra pod labels. |
| podSecurityContext | object | `{"runAsGroup":10001,"runAsNonRoot":true,"runAsUser":10001,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. The image runs as non-root UID 10001. |
| readinessProbe | object | `{"failureThreshold":3,"httpGet":{"path":"/ready","port":"http"},"periodSeconds":5}` | Readiness probe on `/ready` (503 until the database and LangGraph backends respond), as in Aegra's docs. |
| redis.existingSecret | string | `""` | Name of an existing Secret that holds the Redis URL. |
| redis.existingSecretKey | string | `"redis-url"` | Key in `existingSecret` that holds the Redis URL. |
| redis.url | string | `""` | Redis URL, e.g. `redis://redis:6379/0`. Stored in a Secret created by this chart. Ignored when `existingSecret` is set. |
| replicaCount | int | `1` | Number of Aegra pods. More than 1 requires `redis` (Aegra needs Redis to share streaming and the job queue). |
| resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Resources for the Aegra container. |
| securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}` | Container security context. |
| service.port | int | `2026` | Service port. Aegra listens on 2026 inside the container. |
| service.type | string | `"ClusterIP"` | Service type. |
| serviceAccount.annotations | object | `{}` | ServiceAccount annotations. |
| serviceAccount.automount | bool | `false` | Mount the ServiceAccount token. Aegra does not use the Kubernetes API. |
| serviceAccount.create | bool | `true` | Create a ServiceAccount. |
| serviceAccount.name | string | `""` | ServiceAccount name. Generated from the full name if empty. |
| startupProbe | object | `{"failureThreshold":30,"httpGet":{"path":"/live","port":"http"},"periodSeconds":2}` | Startup probe. `/live` checks only that the process is up. |
| terminationGracePeriodSeconds | int | `35` | Seconds Kubernetes waits after SIGTERM. Aegra's docs: a few seconds above `WORKER_DRAIN_TIMEOUT` (default 30) so running agent runs can finish. |
| tolerations | list | `[]` | Tolerations. |
