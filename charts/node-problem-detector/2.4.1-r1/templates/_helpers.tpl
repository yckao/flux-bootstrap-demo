{{- define "npd-wrapper.name" -}}
node-problem-detector
{{- end -}}

{{- define "npd-wrapper.fullname" -}}
node-problem-detector
{{- end -}}

{{- define "npd-wrapper.labels" -}}
app.kubernetes.io/name: {{ include "npd-wrapper.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end -}}

{{- define "npd-wrapper.gateKey" -}}
platform.example.io/npd-rollout-blocked
{{- end -}}

{{- define "npd-wrapper.runnerImage" -}}
ghcr.io/controlplaneio-fluxcd/flux-operator-cli:v0.57.0
{{- end -}}

{{- define "npd-wrapper.validate" -}}
{{- $timeout := int .Values.rollout.perNodeTimeoutSeconds -}}
{{- $maxFailures := int .Values.rollout.maxConsecutivePodFailures -}}
{{- if lt $timeout 1 -}}
{{- fail "rollout.perNodeTimeoutSeconds must be greater than zero" -}}
{{- end -}}
{{- if lt $maxFailures 0 -}}
{{- fail "rollout.maxConsecutivePodFailures cannot be negative" -}}
{{- end -}}
{{- if eq (lower .Values.upstream.image.tag) "latest" -}}
{{- fail "latest image tags are forbidden" -}}
{{- end -}}
{{- if or (ne .Values.upstream.nameOverride "node-problem-detector") (ne .Values.upstream.fullnameOverride "node-problem-detector") -}}
{{- fail "upstream chart names are fixed for hook readiness selectors" -}}
{{- end -}}
{{- $gateExpression := dict "key" (include "npd-wrapper.gateKey" .) "operator" "DoesNotExist" -}}
{{- $requiredTerm := dict "matchExpressions" (list $gateExpression) -}}
{{- $requiredSelector := dict "nodeSelectorTerms" (list $requiredTerm) -}}
{{- $requiredAffinity := dict "nodeAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" $requiredSelector) -}}
{{- if ne (toJson .Values.upstream.affinity) (toJson $requiredAffinity) -}}
{{- fail "upstream.affinity must contain only the required rollout gate" -}}
{{- end -}}
{{- $requiredNodeSelector := dict "kubernetes.io/os" "linux" -}}
{{- if ne (toJson .Values.upstream.nodeSelector) (toJson $requiredNodeSelector) -}}
{{- fail "upstream.nodeSelector must target Linux nodes" -}}
{{- end -}}
{{- if or (ne .Values.upstream.updateStrategy "RollingUpdate") (ne (int .Values.upstream.maxUnavailable) 1) -}}
{{- fail "upstream DaemonSet must use RollingUpdate with maxUnavailable=1" -}}
{{- end -}}
{{- end -}}
