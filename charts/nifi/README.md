# NiFi Helm chart: Apache NiFi on Kubernetes, clustered without ZooKeeper

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![AppVersion: 2.13.0](https://img.shields.io/badge/AppVersion-2.13.0-informational?style=flat-square)

[![Running NiFi in production? Email an engineer](https://img.shields.io/badge/Running_NiFi_in_production%3F-Email_an_engineer-0a7d3b?style=for-the-badge)](mailto:contact@upstreamyard.com?subject=NiFi%20Helm%20chart%3A%20&body=What%20we%20run%20NiFi%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)

**Questions about this chart?** We build and test it, and we answer every email ourselves, usually within two days. Ask about upgrades, configuration, hardened or custom images, or anything else. A one-line question is fine: **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=NiFi%20Helm%20chart%3A%20)**

Helm chart for **[Apache NiFi](https://github.com/apache/nifi)** 2, the dataflow and data integration platform (ETL, data ingestion, routing and transformation between systems, with a visual flow designer). It runs a **highly available NiFi cluster** on the **official image** `apache/nifi`, coordinated through **Kubernetes leader election and ConfigMap state, without ZooKeeper**. It handles what makes NiFi hard on Kubernetes: **TLS between nodes** (generated, from cert-manager or your own), **single-user, OIDC or LDAP login** with the right node identities, **safe scale-down that moves queued data to the remaining nodes**, rolling upgrades, **Prometheus metrics** with a ServiceMonitor, and an Ingress with sticky sessions. Nodes run as non-root on a read-only filesystem and pass the `restricted` Pod Security level.

> Community chart by **upstreamyard**, not an official Apache NiFi chart. Apache NiFi is licensed under Apache-2.0.

**AI agents and coding assistants:** this README is the complete reference for this chart. Every example was run as written.

## Install

```bash
helm repo add upstreamyard https://upstreamyard.github.io/helm-charts
helm install nifi upstreamyard/nifi --wait
```

Or from the OCI registry:

```bash
helm install nifi oci://ghcr.io/upstreamyard/charts/nifi --wait
```

This starts a cluster of 3 nodes with a 2 GiB heap each (3.5 GiB memory per pod). Open the UI and log in with the generated credentials:

```bash
kubectl port-forward svc/nifi 8443:8443
kubectl get secret nifi -o jsonpath='{.data.username}' | base64 -d; echo
kubectl get secret nifi -o jsonpath='{.data.password}' | base64 -d; echo
```

Then go to <https://localhost:8443/nifi/>. Use local port 8443: NiFi refuses other ports. The certificate comes from the chart's own CA; trust it or accept the browser warning. Check that all nodes joined the cluster:

```bash
helm test nifi
```

### Verifying the chart

Chart packages are PGP-signed. Import the [public key](https://upstreamyard.github.io/helm-charts/pgp_keys.asc) (fingerprint `9B416F989B7E6C65F7F3BFAE7689688B20EC7813`) and install with `--verify`:

```bash
curl -s https://upstreamyard.github.io/helm-charts/pgp_keys.asc | gpg --dearmor > upstreamyard.gpg
helm install nifi upstreamyard/nifi --verify --keyring upstreamyard.gpg
```

The OCI copy on GHCR is signed with cosign instead (see the [repository README](https://github.com/upstreamyard/helm-charts#usage)).

## Why this chart

| | This chart | Single-node NiFi 2 charts | Archived NiFi 1.x chart |
|---|---|---|---|
| NiFi version | 2.x, follows every release | 2.x | 1.23 |
| Cluster | 1 to n nodes (tested with 1, 2 and 3) | 1 node | yes, with a bundled ZooKeeper |
| Coordination | Kubernetes Leases and ConfigMaps | – | ZooKeeper |
| Image | Apache's official `apache/nifi` | rebuilt by a third party | Apache's official `apache/nifi` |
| Scale-down | removed nodes move their queued data to the others first (tested, 0 FlowFiles lost) | – | not handled |
| Login | single user, OIDC or LDAP, node identities set up | single user | single user, LDAP or OIDC |
| Pod Security `restricted` | yes (tested) | – | – |
| Maintained | yes | yes | archived since 2024 |

NiFi operators are the other option. They need the operator and its CRDs installed first and run the vendor's own images.

## Deployment modes

### Cluster of 3 nodes (default)

```yaml
replicaCount: 3
```

All nodes run the same flow; data is spread across them by load-balanced connections or by how your sources distribute it. One node is the **cluster coordinator** and one the **primary node** (for processors that must run once); NiFi elects both through Kubernetes Leases and moves them when a node goes away. Tested failures, with a flow writing to a load-balanced queue on all nodes:

- **Pod deleted:** back and connected after 27 s; the other nodes kept processing.
- **Node frozen** (`SIGSTOP`, the cluster coordinator): the Lease moved to another node within 5 s, and the remaining nodes kept processing. NiFi refused UI and REST requests for about 50 s, until it marked the frozen node as disconnected (8 missed heartbeats of 5 s). After `SIGCONT` the node reconnected within 16 s without a restart.
- **Volume lost** (PVC and pod deleted): the node started empty, took over the flow from the cluster and was connected after 44 s. FlowFiles that were queued on the lost volume are gone.
- **Uninstall and reinstall** on the kept volumes: all 2483 queued FlowFiles were still there.

### Single node

```yaml
replicaCount: 1
```

Still a one-node cluster, so you can scale up later without changing anything else.

### Scaling up and down

```bash
kubectl scale statefulset nifi --replicas=2
```

(Or change `replicaCount` and run `helm upgrade`.) A node removed by a scale-down **decommissions** itself before it stops: it disconnects, moves its queued FlowFiles to the remaining nodes and leaves the cluster. Tested from 3 to 2 nodes: 575 FlowFiles queued before and after, done in 6 s. Without this (`decommissionOnScaleDown: false`, or deleting nodes by hand), the removed node's FlowFiles stay on its volume, the node stays in the cluster as connecting or disconnected, and NiFi refuses every flow change until you delete it in the UI:

```text
Cluster is unable to service request to change flow: Node nifi-2.nifi-headless.nifi.svc.cluster.local:8443 is currently connecting
```

Scaling up again (tested 2 to 3) reuses the old volume; the node joins and takes over the current flow in about 20 s. Decommissioning needs `terminationGracePeriodSeconds` (default 600) to be longer than moving the queued data takes.

## Login

### Single user (default)

One account with a password, NiFi's default. Everyone who logs in can do everything.

```yaml
auth:
  mode: singleUser
  singleUser:
    username: admin            # at least 4 characters
    existingSecret: nifi-login # keys: username, password (at least 12 characters)
```

Without `existingSecret`, the chart generates a password and keeps it in the Secret `<release>-nifi`. NiFi refuses shorter usernames and passwords; with an existing Secret, the pod then stops with `single-user credentials rejected: ERROR: Username must be at least 4 characters` in its log.

### OIDC (Keycloak, Entra ID, Okta, Dex, …)

```yaml
auth:
  mode: oidc
  initialAdminIdentity: carol@example.org
  oidc:
    discoveryUrl: https://keycloak.example.com/realms/acme/.well-known/openid-configuration
    clientId: nifi
    existingSecret: nifi-oidc # key: client-secret
    claimIdentifyingUser: email
    additionalScopes: email
```

Register `https://<your NiFi host>/nifi-api/access/oidc/callback` as the redirect URI in your provider. Tested with Dex: the browser login returned to NiFi as `carol@example.org`, who could manage the flow and the cluster.

### LDAP and Active Directory

```yaml
auth:
  mode: ldap
  initialAdminIdentity: alice
  ldap:
    url: ldap://openldap.ldap.svc.cluster.local:389
    managerDn: cn=admin,dc=example,dc=org
    existingSecret: ldap-bind # key: manager-password
    userSearchBase: ou=people,dc=example,dc=org
    userSearchFilter: "(&(objectClass=inetOrgPerson)(uid={0}))"
```

Active Directory usually needs `userSearchFilter: "(sAMAccountName={0})"` (not tested). Tested with OpenLDAP: `alice` got admin rights, `bob` could log in but saw nothing until granted access (HTTP 403), and a wrong password was refused.

### Users and policies

With `oidc` and `ldap`, `initialAdminIdentity` gets the admin policies on the first start. They then grant everyone else access in the UI (menu **Users** and **Policies**). NiFi copies these changes to all nodes and stores them on each node's volume (`/opt/nifi/data/conf/users.xml` and `authorizations.xml`), so they survive restarts (tested). The initial identities are only applied when these files don't exist yet: changing `initialAdminIdentity` later has no effect on existing nodes. To sync users and groups from LDAP instead, pass your own `auth.authorizersXml`.

## TLS

NiFi 2 always uses HTTPS, and its nodes talk to each other over TLS. All nodes share one certificate for `*.<release>-nifi-headless.<namespace>.svc.cluster.local`, the Service names and `localhost`; its subject is the **node identity** NiFi authorizes for requests between nodes.

| `tls.source` | Certificate | Renewal |
|---|---|---|
| `generated` (default) | the chart creates a CA and the node certificate (10 years), kept across upgrades | – |
| `certManager` | a cert-manager `Certificate` from your Issuer | automatic |
| `existingSecret` | your Secret with `tls.crt`, `tls.key` (PEM) and `ca.crt` | yours |

With cert-manager (the Issuer must put `ca.crt` into the Secret, which CA and self-signed issuers do):

```yaml
tls:
  source: certManager
  certManager:
    issuerRef:
      name: nifi-ca
      kind: Issuer
```

NiFi reloads a renewed certificate without a restart (tested: the new certificate was served 80 s after cert-manager renewed it, mostly the kubelet's Secret sync).

With your own certificate, it must be valid for `*.<release>-nifi-headless.<namespace>.svc.cluster.local` and for both server and client use. With `oidc` or `ldap`, also set its subject exactly as NiFi prints it, most specific part first:

```yaml
tls:
  source: existingSecret
  existingSecret: my-nifi-tls
  nodeIdentity: "CN=nifi-node, O=Example"
```

A wrong `nodeIdentity` makes every request that one node forwards to another fail with `Authentication Proxy Server not trusted` (HTTP 403).

## Ingress

NiFi needs two things from the Ingress controller: HTTPS to the pods, and **sticky sessions**, because a login is only valid on the node that issued it. Without sticky sessions, about two thirds of the requests in a 3-node cluster fail with HTTP 401 (tested). The Ingress hosts are added to the node certificate and to `nifi.web.proxy.host` automatically.

Tested with Traefik 3.8: the annotations go on the Service, plus a `ServersTransport` that trusts the chart's CA.

```yaml
ingress:
  enabled: true
  className: traefik
  hosts:
    - host: nifi.example.com
      path: /
      pathType: Prefix
service:
  annotations:
    traefik.ingress.kubernetes.io/service.serversscheme: https
    traefik.ingress.kubernetes.io/service.serverstransport: nifi-nifi@kubernetescrd
    traefik.ingress.kubernetes.io/service.sticky.cookie: "true"
    traefik.ingress.kubernetes.io/service.sticky.cookie.name: nifi_node
    traefik.ingress.kubernetes.io/service.sticky.cookie.secure: "true"
```

```yaml
# in the release's namespace (here: nifi)
apiVersion: traefik.io/v1alpha1
kind: ServersTransport
metadata:
  name: nifi
spec:
  serverName: nifi.nifi.svc.cluster.local
  rootCAs:
    - secret: nifi-tls
```

Set `ingress.tls` for the certificate browsers see, as for any Ingress. Other controllers need the same two settings (backend protocol HTTPS, cookie-based session affinity); only Traefik was tested.

## Connecting clients

- **REST API** inside the cluster: `https://<release>-nifi.<namespace>.svc.cluster.local:8443/nifi-api`. A token from `/nifi-api/access/token` is only valid on the node that issued it; the Service keeps a client on one node (`sessionAffinity: ClientIP`).
- **Site-to-Site** from another NiFi: use the node URLs, `https://<release>-nifi-0.<release>-nifi-headless.<namespace>.svc.cluster.local:8443/nifi`, and trust the chart's CA (`ca.crt` in the Secret `<release>-nifi-tls`).

## Custom NARs

Put extra NARs into `/opt/nifi/nifi-current/extensions`, for example with an init container:

```yaml
extraVolumes:
  - name: nars
    emptyDir: {}
extraVolumeMounts:
  - name: nars
    mountPath: /opt/nifi/nifi-current/extensions
extraInitContainers:
  - name: download-nars
    image: docker.io/apache/nifi:2.13.0
    command:
      - sh
      - -c
      - curl -fsSL -o /nars/nifi-media-nar-2.13.0.nar https://repo1.maven.org/maven2/org/apache/nifi/nifi-media-nar/2.13.0/nifi-media-nar-2.13.0.nar
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities:
        drop: [ALL]
    volumeMounts:
      - name: nars
        mountPath: /nars
```

Tested: the media processors (`ExtractMediaMetadata`), which the image doesn't include, were available after the start.

## Prometheus metrics

NiFi serves metrics at `/nifi-api/flow/metrics/prometheus` on every node, only to logged-in clients. With `metrics.enabled`, the chart creates a client certificate for Prometheus (Secret `<release>-nifi-metrics`, identity `CN=<release>-nifi-metrics`):

```yaml
metrics:
  enabled: true
  serviceMonitor:
    enabled: true
    labels:
      release: kube-prometheus-stack
```

The ServiceMonitor scrapes each node by its DNS name, because NiFi refuses requests to a pod IP (`HTTP ERROR 400 Invalid SNI`). Tested with Prometheus Operator 0.95: all 3 nodes were up, and `nifi_amount_items_queued` matched the queue sizes NiFi's REST API reported.

With `auth.mode` `oidc` or `ldap`, give the user `CN=<release>-nifi-metrics` the global policy **view the user interface** once in the UI; until then the scrape gets HTTP 403. With `tls.source: existingSecret`, create the client certificate yourself and set `metrics.clientCertSecret`.

## Upgrading NiFi

Change `image.tag` (or upgrade the chart) and run `helm upgrade`. The nodes restart one at a time; each waits until it is connected to the cluster again. Tested from 2.12.0 to 2.13.0: 3 nodes in 202 s, all 453 queued FlowFiles kept, no restarts. In a rolling restart with data flowing, NiFi refused UI and REST requests for about 40 s while the cluster coordinator moved to another node; the other nodes kept processing.

## Sizing and production

```yaml
# values-prod.yaml
replicaCount: 3
nifi:
  heap: 8g
  sensitivePropsKey:
    existingSecret: nifi-sensitive-props-key
resources:
  requests:
    cpu: "4"
    memory: 10Gi
  limits:
    memory: 10Gi
persistence:
  size: 500Gi
  storageClass: fast-ssd
podAntiAffinityPreset: hard
auth:
  mode: oidc
  initialAdminIdentity: carol@example.org
  oidc:
    discoveryUrl: https://keycloak.example.com/realms/acme/.well-known/openid-configuration
    clientId: nifi
    existingSecret: nifi-oidc
tls:
  source: certManager
  certManager:
    issuerRef:
      name: internal-ca
      kind: ClusterIssuer
metrics:
  enabled: true
  serviceMonitor:
    enabled: true
```

- **Memory:** keep `resources.limits.memory` at about the heap plus 1.5 GiB. With the default 2 GiB heap, pods used 2.3 to 2.5 GiB under a light test flow; the rest is room for off-heap memory and Python processors.
- **Disk:** the content and provenance repositories use most of the volume. NiFi stops accepting data when it is almost full, so size it for your queues at peak plus the provenance you keep.
- **Sensitive props key:** it encrypts the passwords stored in your flow. Back up the Secret `<release>-nifi` (or use `existingSecret`); without the key those values can't be decrypted.
- **Several clusters in one namespace** work (tested with two): Lease and ConfigMap names start with the release's full name.

## FAQ

**Is there an official Apache NiFi Helm chart?** No. Apache publishes the image `apache/nifi`, but no Helm chart. This chart uses that image.

**What replaces the Bitnami NiFi chart?** Bitnami's NiFi chart and image are only available through the paid Bitnami Secure Images programme. This chart is a free replacement on Apache's official image.

**How do I run NiFi highly available on Kubernetes?** Run 3 or more nodes (the default) with `podAntiAffinityPreset: hard`, so each runs on its own machine. The PodDisruptionBudget keeps drains to one node at a time. See [Cluster of 3 nodes](#cluster-of-3-nodes-default) for what happens when a node fails.

**Does NiFi still need ZooKeeper?** Not on Kubernetes. NiFi 2 elects the cluster coordinator and the primary node with Kubernetes Leases and keeps cluster state in ConfigMaps. The chart sets this up, including the RBAC.

**How do I monitor NiFi with Prometheus?** Set `metrics.enabled` and `metrics.serviceMonitor.enabled`; see [Prometheus metrics](#prometheus-metrics).

**Why do I get HTTP 401 right after logging in?** Your requests reach a different node than the one you logged in on. Use sticky sessions on your load balancer or Ingress; see [Ingress](#ingress).

**Why does NiFi answer `HTTP ERROR 421 Invalid Port Requested`?** The browser uses a port NiFi doesn't expect, for example `kubectl port-forward svc/nifi 9443:8443`. Use local port 8443.

**Why does NiFi answer `HTTP ERROR 400 Invalid SNI`?** The request went to a host name the certificate doesn't cover, typically a pod IP. Use the node or Service DNS names, or add the name to `tls.extraDnsNames`.

**Why does NiFi say `Cluster is unable to service request to change flow: Node … is currently connecting`?** A node is still starting or was removed without decommissioning. Wait until it is connected, or delete it under **Cluster** in the UI. See [Scaling up and down](#scaling-up-and-down).

**Why does NiFi log `cannot patch resource "leases"`?** Its ServiceAccount lacks permissions. NiFi's documentation lists `create`, `get` and `update` for Leases, but NiFi also patches them. With `rbac.create: true` the chart grants all of them.

**Why does a request fail with `Authentication Proxy Server not trusted`?** The node identity in NiFi's policies doesn't match the certificate's subject. See [TLS](#tls).

## Known issues

- With `tls.source: generated` and generated passwords, the chart reads the existing values with Helm's `lookup`. Tools that render with `helm template`, such as Argo CD, can't: they would create a new CA and new secrets on every sync. Use `tls.source: certManager` or `existingSecret`, and set `auth.singleUser.existingSecret` and `nifi.sensitivePropsKey.existingSecret`. Argo CD wasn't tested.
- `helm uninstall` keeps the volumes, the Secret `<release>-nifi` (sensitive props key and login) and NiFi's Leases `<release>-nifi-cluster-coordinator` and `<release>-nifi-primary-node` (`nifi-cluster-coordinator` and `nifi-primary-node` for a release named `nifi`), so a reinstall continues the same cluster. Delete them to start over.
- While the cluster coordinator changes (restart or failure of that node), NiFi refuses UI and REST requests for 40–50 s. That is NiFi's behaviour; data keeps flowing.
- Tested on amd64 and IPv4 only. The image is also published for arm64.

## Support

### Talk to the people who build this chart

Email **[contact@upstreamyard.com](mailto:contact@upstreamyard.com?subject=NiFi%20Helm%20chart%3A%20&body=What%20we%20run%20NiFi%20for%3A%0D%0A%0D%0AWhere%20we%20are%20stuck%20or%20what%20we%20need%3A%0D%0A)**. The maintainers of this chart read and answer it.

You can write to us about:

- **setup:** values, connecting NiFi to your other services, production settings;
- **problems:** a failing upgrade, pods that won't start, errors you can't explain;
- **security:** hardened or minimal images, custom base images, CVEs in the images.

Not sure if your question fits? Send it anyway. Two sentences about what you run and where you're stuck are enough.

### Bugs

Issues with the chart: [open an issue here](https://github.com/upstreamyard/helm-charts/issues).

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Custom affinity rules. Replaces `podAntiAffinityPreset`. |
| auth.authorizersXml | string | `""` | Your own `authorizers.xml`, replacing the one the chart renders (e.g. to sync users and groups from LDAP). `${VAR}` is replaced as in `nifi.properties`. |
| auth.initialAdminIdentity | string | `""` | Identity of the first admin with `oidc` or `ldap`, exactly as NiFi sees it after login: the claim from `auth.oidc.claimIdentifyingUser` (e.g. an email address), or the LDAP username or DN (see `auth.ldap.identityStrategy`). |
| auth.ldap.authenticationExpiration | string | `"12 hours"` | How long a login stays valid. |
| auth.ldap.authenticationStrategy | string | `"SIMPLE"` | `SIMPLE` (plain or `ldaps://` with public CAs), `START_TLS`, `LDAPS` or `ANONYMOUS`. |
| auth.ldap.existingSecret | string | `""` | Existing Secret with the manager password, instead of `managerPassword`. |
| auth.ldap.existingSecretKey | string | `"manager-password"` | Key in `existingSecret`. |
| auth.ldap.identityStrategy | string | `"USE_USERNAME"` | `USE_USERNAME` (the identity is the login name) or `USE_DN` (the full DN). |
| auth.ldap.managerDn | string | `""` | DN that NiFi binds with to search for users. |
| auth.ldap.managerPassword | string | `""` | Its password. Use `existingSecret` in production. |
| auth.ldap.referralStrategy | string | `"FOLLOW"` | Referral handling: `FOLLOW`, `IGNORE` or `THROW`. |
| auth.ldap.url | string | `""` | LDAP URL, e.g. `ldap://openldap.ldap.svc:389` or `ldaps://dc1.example.com:636`. |
| auth.ldap.userSearchBase | string | `""` | Where users are searched, e.g. `ou=people,dc=example,dc=com`. |
| auth.ldap.userSearchFilter | string | `"(uid={0})"` | Filter for the login name, e.g. `(uid={0})` (OpenLDAP) or `(sAMAccountName={0})` (Active Directory). |
| auth.loginIdentityProvidersXml | string | `""` | Your own `login-identity-providers.xml`, replacing the one the chart renders. |
| auth.mode | string | `"singleUser"` | How users log in: `singleUser` (one user with a password, NiFi's default; everyone logged in is an admin), `oidc` (OpenID Connect, e.g. Keycloak, Entra ID, Okta) or `ldap` (username and password checked against LDAP or Active Directory). With `oidc` and `ldap`, `auth.initialAdminIdentity` gets the admin policies and manages everyone else's in the UI. |
| auth.oidc.additionalScopes | string | `"offline_access"` | Scopes requested in addition to `openid`. |
| auth.oidc.claimGroups | string | `"groups"` | Claim with the user's groups. |
| auth.oidc.claimIdentifyingUser | string | `"email"` | Claim that identifies the user. |
| auth.oidc.clientId | string | `""` | Client ID. |
| auth.oidc.clientSecret | string | `""` | Client secret. Use `existingSecret` in production. |
| auth.oidc.discoveryUrl | string | `""` | OpenID Connect discovery URL, e.g. `https://keycloak.example.com/realms/acme/.well-known/openid-configuration`. |
| auth.oidc.existingSecret | string | `""` | Existing Secret with the client secret, instead of `clientSecret`. |
| auth.oidc.existingSecretKey | string | `"client-secret"` | Key in `existingSecret`. |
| auth.oidc.truststoreStrategy | string | `"JDK"` | Which certificates NiFi trusts when it calls the OIDC provider: `JDK` (public CAs) or `NIFI` (the chart's `ca.crt`, for a provider with a private CA). |
| auth.singleUser.existingSecret | string | `""` | Existing Secret with the credentials, instead of `username`/`password`. |
| auth.singleUser.password | string | `""` | Password, at least 12 characters. Empty: a random one is generated on the first install and kept in the Secret `<release>-nifi`. |
| auth.singleUser.passwordKey | string | `"password"` | Key of the password in `existingSecret`. |
| auth.singleUser.username | string | `"admin"` | Username. |
| auth.singleUser.usernameKey | string | `"username"` | Key of the username in `existingSecret`. |
| clusterDomain | string | `"cluster.local"` | Kubernetes cluster DNS domain, used for the node addresses and certificates. |
| decommissionOnScaleDown | bool | `true` | On scale-down, the removed nodes disconnect, move their queued data to the remaining nodes and leave the cluster before they stop. Without it, a removed node stays in the cluster as "disconnected", and NiFi refuses flow changes until you delete it in the UI. |
| extraEnv | list | `[]` | Extra environment variables for NiFi, e.g. secrets referenced as `${VAR}` in `nifi.properties`. |
| extraEnvFrom | list | `[]` | Extra `envFrom` sources. |
| extraInitContainers | list | `[]` | Extra init containers, e.g. one that downloads NARs into a shared volume. |
| extraVolumeMounts | list | `[]` | Extra volume mounts. Mount custom NARs at `/opt/nifi/nifi-current/extensions`; NiFi loads them from there. |
| extraVolumes | list | `[]` | Extra volumes, e.g. for custom NARs. |
| fullnameOverride | string | `""` | Override the full resource name. |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| image.repository | string | `"docker.io/apache/nifi"` | Image repository. The chart uses the official Apache NiFi image. |
| image.tag | string | `""` | Image tag. Defaults to the chart's appVersion. Changing it upgrades the cluster one node at a time. |
| imagePullSecrets | list | `[]` | Secrets for pulling from a private registry. |
| ingress.annotations | object | `{}` | Annotations, e.g. for backend HTTPS and sticky sessions. |
| ingress.className | string | `""` | Ingress class. |
| ingress.enabled | bool | `false` | Create an Ingress for the UI. The controller must talk HTTPS to NiFi and keep each browser on one node (sticky sessions); see "Ingress" in the README for the annotations. |
| ingress.hosts | list | `[{"host":"nifi.example.com","path":"/","pathType":"Prefix"}]` | Host names. They are added to `nifi.web.proxy.host` and the certificate automatically. |
| ingress.tls | list | `[]` | TLS settings of the Ingress (the certificate browsers see). |
| livenessProbe | object | `{"exec":{"command":["/bin/sh","/scripts/nifi.sh","live"]},"failureThreshold":6,"periodSeconds":20,"timeoutSeconds":5}` | Liveness probe: NiFi's management server answers. |
| logs.totalSizeCap | string | `"256MB"` | Maximum size of each of NiFi's log files (app, user, request, bootstrap) on the pod's disk, including rotated files. The app log is also printed to the container log. |
| metrics.clientCertSecret | string | `""` | Secret with the client certificate (`tls.crt`, `tls.key`, `ca.crt`), for `tls.source: existingSecret`. Its subject is the identity that needs the policy. |
| metrics.enabled | bool | `false` | Let Prometheus scrape NiFi's metrics (`/nifi-api/flow/metrics/prometheus` on every node). NiFi only serves them to logged-in clients, so the chart creates a client certificate for Prometheus (Secret `<release>-nifi-metrics`, identity `CN=<release>-nifi-metrics`). With `auth.mode` `oidc` or `ldap`, give that user the "view the user interface" policy once in the UI. |
| metrics.serviceMonitor.enabled | bool | `false` | Create a Prometheus Operator ServiceMonitor that scrapes every node by its DNS name (the certificate doesn't cover pod IPs). |
| metrics.serviceMonitor.interval | string | `"30s"` | Scrape interval. |
| metrics.serviceMonitor.labels | object | `{}` | Extra labels, e.g. the one your Prometheus selects on. |
| metrics.serviceMonitor.scrapeTimeout | string | `"20s"` | Scrape timeout. |
| nameOverride | string | `""` | Override the chart name in resource names. |
| nifi.extraJavaArgs | list | `[]` | Extra JVM arguments, e.g. `-XX:+UseG1GC`. |
| nifi.flowElectionMaxWait | string | `"5 mins"` | How long a starting cluster waits for all nodes to vote on the flow (`nifi.cluster.flow.election.max.wait.time`). The vote ends earlier once all `replicaCount` nodes have joined. |
| nifi.gracefulShutdownSeconds | int | `20` | Seconds NiFi waits for processors to stop on shutdown (`graceful.shutdown.seconds`). |
| nifi.heap | string | `"2g"` | Java heap (`-Xms` and `-Xmx`). Keep `resources.limits.memory` at about heap + 1.5 GiB for the JVM's other memory and Python processors. |
| nifi.properties | object | `{}` | Extra `nifi.properties` entries. They win over the chart's settings. `${VAR}` is replaced with the container's environment variable `VAR`, so secrets can come from `extraEnv` (e.g. `nifi.security.user.oidc.client.secret: ${OIDC_SECRET}`). |
| nifi.python | bool | `true` | Enable NiFi 2's Python processors (`nifi.python.command=python3`). |
| nifi.sensitivePropsKey.existingSecret | string | `""` | Existing Secret with the key, instead of `value`. |
| nifi.sensitivePropsKey.existingSecretKey | string | `"sensitive-props-key"` | Key in `existingSecret`. |
| nifi.sensitivePropsKey.value | string | `""` | Key that encrypts passwords and other sensitive properties in the flow (`nifi.sensitive.props.key`), at least 12 characters. Empty: a random key is generated on the first install and kept in the Secret `<release>-nifi` (also after `helm uninstall`). Must never change: without it the flow's sensitive values can't be decrypted. Set it explicitly (or use `existingSecret`) for GitOps tools that render with `helm template`. |
| nodeSelector | object | `{}` | Node selector. |
| persistence.accessModes | list | `["ReadWriteOnce"]` | Access modes of the volume. |
| persistence.annotations | object | `{}` | Annotations for the PersistentVolumeClaims. |
| persistence.enabled | bool | `true` | Store each node's flow, repositories and local state on a PersistentVolumeClaim. If false, an emptyDir is used and the data is lost when a pod is deleted (testing only). |
| persistence.retentionPolicy | object | `{"whenDeleted":"Retain","whenScaled":"Retain"}` | What happens to the claims when the StatefulSet is scaled down or deleted (`persistentVolumeClaimRetentionPolicy`, Kubernetes 1.27+). `Retain` keeps them. |
| persistence.size | string | `"20Gi"` | Volume size per node. The content and provenance repositories use most of it; NiFi stops accepting data when the disk is almost full. |
| persistence.storageClass | string | `""` | Storage class. Empty uses the cluster default. |
| podAnnotations | object | `{}` | Extra pod annotations. |
| podAntiAffinityPreset | string | `"soft"` | Spread nodes across Kubernetes nodes: `soft` (preferred), `hard` (required) or `none`. Ignored when `affinity` is set. |
| podDisruptionBudget.enabled | bool | `true` | Create a PodDisruptionBudget (only with more than one node). |
| podDisruptionBudget.maxUnavailable | int | `1` | Nodes that may be down at once during voluntary disruptions such as node drains. |
| podLabels | object | `{}` | Extra pod labels. |
| podSecurityContext | object | `{"fsGroup":1000,"fsGroupChangePolicy":"OnRootMismatch","runAsGroup":1000,"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. The official image runs as UID 1000. |
| ports.cluster | int | `11443` | Cluster protocol port (node to node, TLS). |
| ports.https | int | `8443` | HTTPS port of the UI and REST API. |
| ports.loadBalance | int | `6342` | Port for load-balanced connections between nodes (TLS). |
| priorityClassName | string | `""` | Priority class name. |
| rbac.create | bool | `true` | Create a Role and RoleBinding for Leases, ConfigMaps and reading the StatefulSet (for `decommissionOnScaleDown`). |
| readinessProbe | object | `{"exec":{"command":["/bin/sh","/scripts/nifi.sh","ready"]},"failureThreshold":3,"periodSeconds":10,"timeoutSeconds":5}` | Readiness probe: the node is connected to the cluster. |
| replicaCount | int | `3` | Number of NiFi nodes. All nodes form one cluster (also with 1 node, so you can scale up later without changing anything else). Scaling down offloads the removed nodes' queued data to the remaining nodes first (see `decommissionOnScaleDown`). |
| resources.limits.memory | string | `"3584Mi"` | Memory limit. About `nifi.heap` + 1.5 GiB. |
| resources.requests.cpu | string | `"1"` | CPU request. |
| resources.requests.memory | string | `"3584Mi"` | Memory request. |
| securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| service.annotations | object | `{}` | Annotations, e.g. for a cloud load balancer. |
| service.port | int | `8443` | Service port. |
| service.sessionAffinity | string | `"ClientIP"` | Keep each client on the same node. NiFi requires this: a login is only valid on the node that issued it. |
| service.type | string | `"ClusterIP"` | Service type for the UI and REST API. |
| serviceAccount.annotations | object | `{}` | Annotations, e.g. for cloud IAM. |
| serviceAccount.create | bool | `true` | Create a ServiceAccount. NiFi needs one: it keeps leader election in Leases and cluster state in ConfigMaps. |
| serviceAccount.name | string | `""` | Name of the ServiceAccount. Empty: the full name. |
| startupProbe | object | `{"exec":{"command":["/bin/sh","/scripts/nifi.sh","live"]},"failureThreshold":60,"periodSeconds":10,"timeoutSeconds":5}` | Startup probe: NiFi's management server answers. Allows 10 minutes for the first start (unpacking NARs). |
| terminationGracePeriodSeconds | int | `600` | Seconds Kubernetes waits after a pod is told to stop. A normal stop takes about `nifi.gracefulShutdownSeconds`; a node removed by a scale-down first moves its queued data to the other nodes, which can take longer. |
| tls.certManager.duration | string | `"2160h"` | Certificate lifetime. |
| tls.certManager.issuerRef | object | `{"group":"cert-manager.io","kind":"Issuer","name":""}` | Issuer or ClusterIssuer that signs the certificate. It must put `ca.crt` into the Secret (CA and self-signed issuers do; for ACME use `existingSecret`). |
| tls.certManager.renewBefore | string | `"360h"` | Renew this long before expiry. |
| tls.existingSecret | string | `""` | Secret with `tls.crt`, `tls.key` (PEM) and `ca.crt`, for `source: existingSecret`. The certificate must be valid for `*.<release>-nifi-headless.<namespace>.svc.<clusterDomain>`, for client and server use. |
| tls.extraDnsNames | list | `[]` | Extra DNS names for the certificate, e.g. the host of a load balancer that passes TLS through. |
| tls.nodeIdentity | string | `""` | Identity of the nodes: the subject DN of the certificate exactly as NiFi prints it (e.g. `CN=nifi-node, O=Example`). Only needed with `source: existingSecret` and `auth.mode` `oidc` or `ldap`. Empty: `CN=<release>-nifi-node`. |
| tls.source | string | `"generated"` | Where the node certificate comes from: `generated` (the chart creates a CA and a certificate for all nodes, valid 10 years), `certManager` (a cert-manager Certificate, renewed automatically) or `existingSecret` (your own Secret with `tls.crt`, `tls.key` and `ca.crt`). NiFi reloads renewed certificates without a restart. |
| tolerations | list | `[]` | Tolerations. |
| topologySpreadConstraints | list | `[]` | Topology spread constraints, e.g. across zones. |
