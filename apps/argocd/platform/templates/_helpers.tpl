{{- define "platform.host" -}}
{{- $ctx := index . 0 -}}
{{- printf "%s%s.%s" (index . 1) $ctx.Values.hostSuffix (required "domain is required" $ctx.Values.domain) -}}
{{- end -}}
