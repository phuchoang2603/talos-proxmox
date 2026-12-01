{{- define "resource-policy.declared" -}}
variables.{{ .list }}.map(c,
  has(c.resources.limits) && 'memory' in c.resources.limits ? quantity(c.resources.limits['memory']).asInteger() :
  has(c.resources.requests) && 'memory' in c.resources.requests ? quantity(c.resources.requests['memory']).asInteger() :
  quantity({{ $.Values.defaultMemory | quote }}).asInteger())
{{- end -}}

{{- define "resource-policy.patches" -}}
{{- $field := .field -}}
{{- $list := printf "variables.%s" .field -}}
{{- $declared := printf "variables.%sDeclared" .prefix -}}
lists.range(size({{ $list }})).map(i,
  (has({{ $list }}[i].resources.limits) && 'cpu' in {{ $list }}[i].resources.limits
    ? [JSONPatch{op: 'remove', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits/cpu'}] : []) +
  [
    has({{ $list }}[i].resources.limits)
      ? JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits/memory', value: string({{ $declared }}[i] * variables.limitPercent / 100)}
      : JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits', value: {'memory': string({{ $declared }}[i] * variables.limitPercent / 100)}},
    has({{ $list }}[i].resources.requests)
      ? JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/requests/memory', value: string({{ $declared }}[i] * variables.requestPercent / 100)}
      : JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/requests', value: {'memory': string({{ $declared }}[i] * variables.requestPercent / 100)}}]
).flatten()
{{- end -}}
