{{- define "platform-models.podSecurity" -}}
runAsNonRoot: true
runAsUser: {{ .uid }}
runAsGroup: {{ .uid }}
fsGroup: {{ .uid }}
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "platform-models.containerSecurity" -}}
allowPrivilegeEscalation: false
capabilities:
  drop: [ALL]
{{- end -}}


{{- define "platform-models.stagePod" -}}
restartPolicy: Never
automountServiceAccountToken: false
securityContext:
  {{- include "platform-models.podSecurity" .root.Values.vllm | nindent 2 }}
nodeSelector:
  {{- toYaml .root.Values.modelStore.nodeSelector | nindent 2 }}
containers:
  - name: hf-download
    image: {{ .root.Values.vllm.image }}
    command:
      - timeout
      - {{ .root.Values.modelStore.attemptSeconds | quote }}
      - hf
      - download
      - {{ .model.repo }}
      - --revision={{ .model.revision }}
      - --local-dir=/models/{{ .model.repo }}/{{ .model.revision }}
      - --max-workers=4
    env:
      - {name: HOME, value: /tmp}
      - {name: HF_HOME, value: /tmp/hf}
      - {name: HF_HUB_DOWNLOAD_TIMEOUT, value: "60"}
      - {name: HF_HUB_DISABLE_TELEMETRY, value: "1"}
    resources:
      {{- toYaml .root.Values.modelStore.resources | nindent 6 }}
    securityContext:
      runAsNonRoot: true
      {{- include "platform-models.containerSecurity" .root | nindent 6 }}
    volumeMounts:
      - {name: tmp, mountPath: /tmp}
      - {name: models, mountPath: /models}
volumes:
  - name: tmp
    emptyDir: {}
  - name: models
    persistentVolumeClaim:
      claimName: model-store
{{- end -}}
