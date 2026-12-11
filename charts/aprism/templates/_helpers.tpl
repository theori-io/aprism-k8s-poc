{{/*
Labels. Call with (dict "root" $ "name" "<component>").
*/}}
{{- define "aprism.labels" -}}
{{ include "aprism.selectorLabels" . }}
app.kubernetes.io/part-of: aprism
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version }}
{{- end }}

{{- define "aprism.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{/*
Image reference. Call with (dict "root" $ "image" .Values.<component>.image).
*/}}
{{- define "aprism.image" -}}
{{- $repo := .image.repository -}}
{{- if not (contains "/" $repo) -}}
{{- $repo = printf "%s/%s" (required "image.registry is required" .root.Values.image.registry) $repo -}}
{{- end -}}
{{- $tag := toString (.image.tag | default .root.Values.image.tag | default "") -}}
{{- printf "%s:%s" $repo (required (printf "a tag for %s is required (image.tag, or its own image.tag)" .image.repository) $tag) -}}
{{- end }}

{{- define "aprism.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
nodeSelector, tolerations and affinity of a component's values.
*/}}
{{- define "aprism.scheduling" -}}
{{- with .nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Public host. Call with (dict "root" $ "name" "console|api|agent|extension|attachments").
*/}}
{{- define "aprism.host" -}}
{{- $domain := .root.Values.domain -}}
{{- $host := index .root.Values.hosts .name -}}
{{- if $host -}}
{{- $host -}}
{{- else if eq .name "console" -}}
{{- required "domain is required" $domain -}}
{{- else -}}
{{- printf "%s.%s" .name (required "domain is required" $domain) -}}
{{- end -}}
{{- end }}

{{- define "aprism.secretName" -}}
{{- .Values.secrets.existingSecret | default "aprism" -}}
{{- end }}

{{- define "aprism.mitmCASecretName" -}}
{{- .Values.mitmCA.existingSecret | default "aprism-mitm-ca" -}}
{{- end }}

{{- define "aprism.attachmentsClaim" -}}
{{- .Values.attachmentsVolume.existingClaim | default "attachments" -}}
{{- end }}

{{/*
An env entry from the aprism Secret. Call with
(dict "root" $ "key" "<KEY>" ["name" "<ENV NAME>"] ["optional" true]).
*/}}
{{- define "aprism.secretEnv" -}}
- name: {{ .name | default .key }}
  valueFrom:
    secretKeyRef:
      name: {{ include "aprism.secretName" .root }}
      key: {{ .key }}
      {{- if .optional }}
      optional: true
      {{- end }}
{{- end }}

{{- define "aprism.dbHost" -}}
{{- if .Values.postgresql.enabled -}}
postgres
{{- else -}}
{{- required "db.host is required when postgresql.enabled is false" .Values.db.host -}}
{{- end -}}
{{- end }}

{{/*
DB_* for every component. agent-server, extension-server and radar build
DATABASE_URL from these with sslmode=require (agent-server/config/config.go);
api-server in deploy/entrypoint.sh.
*/}}
{{- define "aprism.dbEnv" -}}
- name: DB_HOST
  value: {{ include "aprism.dbHost" . | quote }}
- name: DB_PORT
  value: {{ .Values.db.port | quote }}
- name: DB_NAME
  value: {{ .Values.db.name | quote }}
- name: DB_USERNAME
  value: {{ .Values.db.username | quote }}
{{ include "aprism.secretEnv" (dict "root" . "key" "DB_PASSWORD") }}
{{- end }}

{{- define "aprism.inferenceApiUrl" -}}
{{- if .Values.apiServer.inferenceApiUrl -}}
{{- .Values.apiServer.inferenceApiUrl -}}
{{- else if .Values.inferenceApi.enabled -}}
http://inference-api:8080
{{- end -}}
{{- end }}

{{/*
api-server's environment, shared by the migration Job: besides the schema,
the migration registers INFERENCE_API_URL / CLASSIFIER_API_URL as inference
services. Rendered inline rather than from a ConfigMap so that a pre-upgrade
migration sees the new values, and a change rolls the pods.
*/}}
{{- define "aprism.apiServerEnv" -}}
{{ include "aprism.dbEnv" . }}
- name: ENVIRONMENT
  value: {{ .Values.environment | quote }}
- name: ENABLE_JSON_LOGGER
  value: "true"
# The ingress controller appends the client to X-Forwarded-For.
- name: CLIENT_IP_HEADER
  value: x-forwarded-for
- name: PUBLIC_API_BASE_URL
  value: {{ printf "https://%s" (include "aprism.host" (dict "root" . "name" "api")) | quote }}
- name: CORS_ORIGIN
  value: {{ printf "https://%s" (include "aprism.host" (dict "root" . "name" "console")) | quote }}
- name: EMAIL_SIGNUP_PAGE_URL_FORMAT
  value: {{ printf "https://%s/invitation/{}" (include "aprism.host" (dict "root" . "name" "console")) | quote }}
- name: FILES_BACKEND
  value: local
- name: FILES_LOCAL_URL_PREFIX
  value: {{ printf "https://%s" (include "aprism.host" (dict "root" . "name" "attachments")) | quote }}
- name: FILES_LOCAL_DIR
  value: /app/attachments
- name: MAIL_BACKEND
  value: {{ .Values.apiServer.mail.backend | quote }}
{{- if eq .Values.apiServer.mail.backend "smtp" }}
- name: MAIL_SMTP_HOST
  value: {{ required "apiServer.mail.smtpHost is required for the smtp mail backend" .Values.apiServer.mail.smtpHost | quote }}
- name: MAIL_SMTP_PORT
  value: {{ .Values.apiServer.mail.smtpPort | quote }}
{{- end }}
{{- with (include "aprism.inferenceApiUrl" .) }}
- name: INFERENCE_API_URL
  value: {{ . | quote }}
{{- end }}
{{- with .Values.apiServer.classifierApiUrl }}
- name: CLASSIFIER_API_URL
  value: {{ . | quote }}
{{- end }}
- name: CLASSIFIER_TAXONOMY
  value: {{ .Values.apiServer.classifierTaxonomy | quote }}
- name: AGENT_SERVER_INTERNAL_URL
  value: http://agent-server:8580
- name: SCHEDULER_ENABLED
  value: {{ .Values.apiServer.schedulerEnabled | quote }}
# No Datadog agent. Left on, ddtrace-run retries it on every span.
- name: DD_TRACE_ENABLED
  value: "false"
- name: DD_PROFILING_ENABLED
  value: "false"
{{ include "aprism.secretEnv" (dict "root" . "key" "INFERENCE_API_KEY") }}
{{ include "aprism.secretEnv" (dict "root" . "key" "AGENT_SERVER_INTERNAL_API_KEY") }}
{{ include "aprism.secretEnv" (dict "root" . "key" "ADMIN_API_KEY") }}
{{ include "aprism.secretEnv" (dict "root" . "key" "HMAC_SECRET") }}
{{ include "aprism.secretEnv" (dict "root" . "key" "MAIL_SMTP_USERNAME" "optional" true) }}
{{ include "aprism.secretEnv" (dict "root" . "key" "MAIL_SMTP_PASSWORD" "optional" true) }}
{{ include "aprism.secretEnv" (dict "root" . "key" "MAIL_POSTMARK_TOKEN" "optional" true) }}
{{ include "aprism.secretEnv" (dict "root" . "key" "SENTRY_DSN" "optional" true) }}
{{ include "aprism.secretEnv" (dict "root" . "key" "PORTAL_PSK" "optional" true) }}
{{- with .Values.apiServer.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Pod annotation that rolls pods when the chart's Secret changes.
*/}}
{{- define "aprism.secretChecksum" -}}
{{- if not .Values.secrets.existingSecret -}}
checksum/secret: {{ include (print .Template.BasePath "/secret.yaml") . | sha256sum }}
{{- end -}}
{{- end }}
