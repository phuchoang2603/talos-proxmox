{{- define "resource-policy.patches" -}}
{{- $field := .field -}}
{{- $list := printf "variables.%s" .list -}}
{{- $limits := printf "variables.%sLimits" .prefix -}}
{{- $requests := printf "variables.%sRequests" .prefix -}}
{{- $targets := printf "variables.%sTargets" .prefix -}}
lists.range(size({{ $list }})).map(i,
  (has({{ $list }}[i].resources.limits) && 'cpu' in {{ $list }}[i].resources.limits
    ? [JSONPatch{op: 'remove', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits/cpu'}] : []) +
  ({{ $limits }}[i] == '' && {{ $requests }}[i] != ''
    ? [has({{ $list }}[i].resources.limits)
        ? JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits/memory', value: {{ $requests }}[i]}
        : JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/limits', value: {'memory': {{ $requests }}[i]}}] : []) +
  ({{ $limits }}[i] != ''
    ? [has({{ $list }}[i].resources.requests)
        ? JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/requests/memory', value: {{ $targets }}[i]}
        : JSONPatch{op: 'add', path: '/spec/{{ $field }}/' + string(i) + '/resources/requests', value: {'memory': {{ $targets }}[i]}}] : [])
).flatten()
{{- end -}}
