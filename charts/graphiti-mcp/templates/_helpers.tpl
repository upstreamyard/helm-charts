{{- define "graphiti-mcp.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "graphiti-mcp.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "graphiti-mcp.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "graphiti-mcp.selectorLabels" -}}
app.kubernetes.io/name: {{ include "graphiti-mcp.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Selector of the server pods; the test pod doesn't match it. */}}
{{- define "graphiti-mcp.serverSelectorLabels" -}}
{{ include "graphiti-mcp.selectorLabels" . }}
app.kubernetes.io/component: server
{{- end }}

{{- define "graphiti-mcp.labels" -}}
helm.sh/chart: {{ include "graphiti-mcp.chart" . }}
{{ include "graphiti-mcp.selectorLabels" . }}
app.kubernetes.io/version: {{ include "graphiti-mcp.tag" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "graphiti-mcp.tag" -}}
{{- default (printf "%s-standalone" .Chart.AppVersion) .Values.image.tag | trunc 63 }}
{{- end }}

{{- define "graphiti-mcp.image" -}}
{{- printf "%s:%s" .Values.image.repository (include "graphiti-mcp.tag" .) }}
{{- end }}

{{- define "graphiti-mcp.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "graphiti-mcp.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/* Label that lets a pod through the NetworkPolicy (the helm test pod has it). */}}
{{- define "graphiti-mcp.clientLabel" -}}
{{- printf "%s-client" (include "graphiti-mcp.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Settings of the selected database (.Values.database.falkordb or .neo4j). */}}
{{- define "graphiti-mcp.db" -}}
{{- toJson (index .Values.database .Values.database.provider) }}
{{- end }}

{{/* "true" when the chart's Secret has the database password. */}}
{{- define "graphiti-mcp.dbPasswordInSecret" -}}
{{- $db := include "graphiti-mcp.db" . | fromJson }}
{{- if and $db.password (not $db.existingSecret) }}true{{ end }}
{{- end }}

{{/* "true" when the chart creates its Secret. */}}
{{- define "graphiti-mcp.hasSecret" -}}
{{- if or .Values.apiKeys (include "graphiti-mcp.dbPasswordInSecret" .) }}true{{ end }}
{{- end }}

{{/* Fail early with a clear message on invalid combinations. */}}
{{- define "graphiti-mcp.validate" -}}
{{- if gt (int .Values.replicaCount) 1 }}
{{- fail "graphiti-mcp: replicaCount must be 0 or 1. MCP sessions and the episode queue live in the pod's memory, so a second replica answers 'Session not found' to clients of the first one" }}
{{- end }}
{{- if not (has .Values.database.provider (list "falkordb" "neo4j")) }}
{{- fail "graphiti-mcp: database.provider must be falkordb or neo4j" }}
{{- end }}
{{- $db := include "graphiti-mcp.db" . | fromJson }}
{{- if not $db.uri }}
{{- fail (printf "graphiti-mcp: set database.%s.uri, the address of your %s (the chart doesn't install a database)" .Values.database.provider (ternary "FalkorDB, e.g. redis://falkordb-falkordb.db.svc:6379" "Neo4j, e.g. bolt://neo4j.db.svc:7687" (eq .Values.database.provider "falkordb"))) }}
{{- end }}
{{- if and (eq .Values.database.provider "falkordb") (not (hasPrefix "redis://" $db.uri)) }}
{{- fail "graphiti-mcp: database.falkordb.uri must start with redis:// (Graphiti's FalkorDB driver doesn't support TLS or Sentinel)" }}
{{- end }}
{{- if and (eq .Values.database.provider "neo4j") (not $db.password) (not $db.existingSecret) }}
{{- fail "graphiti-mcp: Neo4j needs a password: set database.neo4j.password or database.neo4j.existingSecret" }}
{{- end }}
{{- range $key := list "server" "database" }}
{{- if hasKey $.Values.config $key }}
{{- fail (printf "graphiti-mcp: config.%s is set by the chart; use %s instead" $key (ternary "service.port" "database.*" (eq $key "server"))) }}
{{- end }}
{{- end }}
{{- if and .Values.apiKeys .Values.existingApiKeysSecret }}
{{- fail "graphiti-mcp: set apiKeys or existingApiKeysSecret, not both" }}
{{- end }}
{{- if and .Values.httpRoute.enabled (not .Values.httpRoute.parentRefs) }}
{{- fail "graphiti-mcp: httpRoute.enabled needs httpRoute.parentRefs (the Gateway to attach to)" }}
{{- end }}
{{- if le (int .Values.terminationGracePeriodSeconds) (int .Values.preStopSleepSeconds) }}
{{- fail "graphiti-mcp: terminationGracePeriodSeconds must be greater than preStopSleepSeconds" }}
{{- end }}
{{- end }}

{{/* The server's config.yaml. Passwords and API keys stay ${VAR} references to the environment. */}}
{{- define "graphiti-mcp.configYaml" -}}
{{- $db := include "graphiti-mcp.db" . | fromJson }}
{{- $provider := dict }}
{{- if eq .Values.database.provider "falkordb" }}
{{- $provider = dict "uri" $db.uri "password" "${FALKORDB_PASSWORD:}" "database" $db.database }}
{{- with $db.username }}{{ $_ := set $provider "username" . }}{{ end }}
{{- else }}
{{- $provider = dict "uri" $db.uri "username" $db.username "password" "${NEO4J_PASSWORD}" "database" $db.database }}
{{- end }}
{{- $config := dict
  "server" (dict "transport" "http" "host" "0.0.0.0" "port" 8000)
  "database" (dict "provider" .Values.database.provider "providers" (dict .Values.database.provider $provider))
}}
{{- range $key, $value := .Values.config }}
{{- $_ := set $config $key $value }}
{{- end }}
{{- toYaml $config }}
{{- end }}
