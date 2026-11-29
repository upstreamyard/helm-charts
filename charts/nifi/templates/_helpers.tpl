{{- define "nifi.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "nifi.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 40 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 40 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "nifi.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "nifi.selectorLabels" -}}
app.kubernetes.io/name: {{ include "nifi.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "nifi.labels" -}}
helm.sh/chart: {{ include "nifi.chart" . }}
{{ include "nifi.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "nifi.image" -}}
{{- printf "%s:%s" .Values.image.repository (default .Chart.AppVersion .Values.image.tag) }}
{{- end }}

{{- define "nifi.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "nifi.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "nifi.headless" -}}
{{- printf "%s-headless" (include "nifi.fullname" .) }}
{{- end }}

{{/* DNS name of node $i. Called with (list $ $i). */}}
{{- define "nifi.nodeHost" -}}
{{- $ := index . 0 }}
{{- printf "%s-%d.%s.%s.svc.%s" (include "nifi.fullname" $) (int (index . 1)) (include "nifi.headless" $) $.Release.Namespace $.Values.clusterDomain }}
{{- end }}

{{/* Secret with the chart's generated credentials (sensitive props key, single-user login). */}}
{{- define "nifi.secretName" -}}
{{- include "nifi.fullname" . }}
{{- end }}

{{- define "nifi.tlsSecretName" -}}
{{- if eq .Values.tls.source "existingSecret" }}
{{- .Values.tls.existingSecret }}
{{- else }}
{{- printf "%s-tls" (include "nifi.fullname" .) }}
{{- end }}
{{- end }}

{{- define "nifi.nodeIdentity" -}}
{{- if .Values.tls.nodeIdentity }}
{{- .Values.tls.nodeIdentity }}
{{- else }}
{{- printf "CN=%s-node" (include "nifi.fullname" .) }}
{{- end }}
{{- end }}

{{/* Host names the certificate is valid for, as a list. */}}
{{- define "nifi.dnsNames" -}}
{{- $full := include "nifi.fullname" . }}
{{- $ns := .Release.Namespace }}
{{- $names := list
  (printf "*.%s.%s.svc.%s" (include "nifi.headless" .) $ns .Values.clusterDomain)
  (printf "%s.%s.svc.%s" $full $ns .Values.clusterDomain)
  (printf "%s.%s.svc" $full $ns)
  (printf "%s.%s" $full $ns)
  $full
  "localhost" }}
{{- if .Values.ingress.enabled }}
{{- range .Values.ingress.hosts }}{{ $names = append $names .host }}{{ end }}
{{- end }}
{{- range .Values.tls.extraDnsNames }}{{ $names = append $names . }}{{ end }}
{{- toYaml (uniq $names) }}
{{- end }}

{{/*
Allowed Host headers (nifi.web.proxy.host): the Service names, port-forwarding to localhost and
the Ingress hosts. Node names are always allowed by NiFi.
*/}}
{{- define "nifi.proxyHosts" -}}
{{- $full := include "nifi.fullname" . }}
{{- $ns := .Release.Namespace }}
{{- $p := int .Values.ports.https }}
{{- $sp := int .Values.service.port }}
{{- $hosts := list }}
{{- range $h := list $full (printf "%s.%s" $full $ns) (printf "%s.%s.svc" $full $ns) (printf "%s.%s.svc.%s" $full $ns $.Values.clusterDomain) "localhost" "127.0.0.1" }}
{{- $hosts = append $hosts $h }}
{{- $hosts = append $hosts (printf "%s:%d" $h $p) }}
{{- $hosts = append $hosts (printf "%s:%d" $h $sp) }}
{{- end }}
{{- if .Values.ingress.enabled }}
{{- range .Values.ingress.hosts }}
{{- $hosts = append $hosts .host }}
{{- $hosts = append $hosts (printf "%s:443" .host) }}
{{- end }}
{{- end }}
{{- range .Values.tls.extraDnsNames }}
{{- $hosts = append $hosts . }}
{{- end }}
{{- join "," (uniq $hosts) }}
{{- end }}

{{/*
A value from the chart's Secret: the one kept from an earlier install, else a new random one.
Called with (list $ "<key>" <length>).
*/}}
{{- define "nifi.keptRandom" -}}
{{- $ := index . 0 }}
{{- $key := index . 1 }}
{{- $secret := lookup "v1" "Secret" $.Release.Namespace (include "nifi.secretName" $) }}
{{- $existing := "" }}
{{- if $secret }}{{ $existing = index ($secret.data | default dict) $key | default "" }}{{ end }}
{{- if $existing }}{{ $existing | b64dec }}{{ else }}{{ randAlphaNum (int (index . 2)) }}{{ end }}
{{- end }}

{{/* Fail early with a clear message on invalid combinations. */}}
{{- define "nifi.validate" -}}
{{- if lt (int .Values.replicaCount) 1 }}
{{- fail "nifi: replicaCount must be at least 1" }}
{{- end }}
{{- $k := .Values.nifi.sensitivePropsKey.value }}
{{- if and $k (lt (len $k) 12) }}
{{- fail "nifi: nifi.sensitivePropsKey.value must be at least 12 characters" }}
{{- end }}
{{- $mode := .Values.auth.mode }}
{{- if not (has $mode (list "singleUser" "oidc" "ldap")) }}
{{- fail "nifi: auth.mode must be singleUser, oidc or ldap" }}
{{- end }}
{{- if eq $mode "singleUser" }}
{{- if and (not .Values.auth.singleUser.existingSecret) (lt (len .Values.auth.singleUser.username) 4) }}
{{- fail "nifi: auth.singleUser.username must be at least 4 characters (NiFi refuses shorter ones)" }}
{{- end }}
{{- $pw := .Values.auth.singleUser.password }}
{{- if and $pw (lt (len $pw) 12) (not .Values.auth.singleUser.existingSecret) }}
{{- fail "nifi: auth.singleUser.password must be at least 12 characters (NiFi refuses shorter ones)" }}
{{- end }}
{{- else }}
{{- if and (not .Values.auth.initialAdminIdentity) (not .Values.auth.authorizersXml) }}
{{- fail (printf "nifi: auth.mode=%s needs auth.initialAdminIdentity, the user who gets admin rights" $mode) }}
{{- end }}
{{- if and (eq .Values.tls.source "existingSecret") (not .Values.tls.nodeIdentity) (not .Values.auth.authorizersXml) }}
{{- fail (printf "nifi: auth.mode=%s with tls.source=existingSecret needs tls.nodeIdentity, the subject DN of your certificate" $mode) }}
{{- end }}
{{- end }}
{{- if and (eq $mode "oidc") (not .Values.auth.loginIdentityProvidersXml) }}
{{- if or (not .Values.auth.oidc.discoveryUrl) (not .Values.auth.oidc.clientId) }}
{{- fail "nifi: auth.mode=oidc needs auth.oidc.discoveryUrl and auth.oidc.clientId" }}
{{- end }}
{{- if and (not .Values.auth.oidc.clientSecret) (not .Values.auth.oidc.existingSecret) }}
{{- fail "nifi: auth.mode=oidc needs auth.oidc.clientSecret or auth.oidc.existingSecret" }}
{{- end }}
{{- end }}
{{- if and (eq $mode "ldap") (not .Values.auth.loginIdentityProvidersXml) }}
{{- if or (not .Values.auth.ldap.url) (not .Values.auth.ldap.userSearchBase) }}
{{- fail "nifi: auth.mode=ldap needs auth.ldap.url and auth.ldap.userSearchBase" }}
{{- end }}
{{- end }}
{{- if not (has .Values.tls.source (list "generated" "certManager" "existingSecret")) }}
{{- fail "nifi: tls.source must be generated, certManager or existingSecret" }}
{{- end }}
{{- if and (eq .Values.tls.source "existingSecret") (not .Values.tls.existingSecret) }}
{{- fail "nifi: tls.source=existingSecret needs tls.existingSecret" }}
{{- end }}
{{- if and .Values.metrics.enabled (eq .Values.tls.source "existingSecret") (not .Values.metrics.clientCertSecret) }}
{{- fail "nifi: metrics.enabled with tls.source=existingSecret needs metrics.clientCertSecret" }}
{{- end }}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.metrics.enabled) }}
{{- fail "nifi: metrics.serviceMonitor.enabled needs metrics.enabled" }}
{{- end }}
{{- if and (eq .Values.tls.source "certManager") (not .Values.tls.certManager.issuerRef.name) }}
{{- fail "nifi: tls.source=certManager needs tls.certManager.issuerRef.name" }}
{{- end }}
{{- end }}

{{- define "nifi.volumeMounts" -}}
- name: conf
  mountPath: /opt/nifi/nifi-current/conf
- name: data
  mountPath: /opt/nifi/data
- name: work
  mountPath: /opt/nifi/nifi-current/work
- name: logs
  mountPath: /opt/nifi/nifi-current/logs
- name: run
  mountPath: /opt/nifi/nifi-current/run
- name: tmp
  mountPath: /tmp
- name: scripts
  mountPath: /scripts
  readOnly: true
- name: chart-config
  mountPath: /chart-config
  readOnly: true
- name: tls
  mountPath: /opt/nifi/tls
  readOnly: true
{{- end }}

{{/* Escape a value for an XML element. */}}
{{- define "nifi.xml" -}}
{{- . | toString | replace "&" "&amp;" | replace "<" "&lt;" | replace ">" "&gt;" }}
{{- end }}

{{- define "nifi.metricsSecretName" -}}
{{- if eq .Values.tls.source "existingSecret" }}
{{- .Values.metrics.clientCertSecret }}
{{- else }}
{{- printf "%s-metrics" (include "nifi.fullname" .) }}
{{- end }}
{{- end }}

{{- define "nifi.metricsIdentity" -}}
{{- printf "CN=%s-metrics" (include "nifi.fullname" .) }}
{{- end }}
