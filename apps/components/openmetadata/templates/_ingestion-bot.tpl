{{- define "openmetadata.ingestionBot.podSpec" -}}
{{- $config := .Values.openmetadata.openmetadata.config }}
{{- $admin := first $config.authorizer.initialAdmins }}
restartPolicy: OnFailure
serviceAccountName: ingestion-bot-sync
securityContext:
  runAsNonRoot: true
  runAsUser: 50000
  runAsGroup: 0
  seccompProfile: {type: RuntimeDefault}
containers:
  - name: sync
    image: {{ required "ingestionBot.image is required" .Values.ingestionBot.image }}
    command: [python, -I, /sync/ingestion_bot_sync.py]
    env:
      - {name: OPENMETADATA_URL, value: http://openmetadata:8585}
      - {name: TOKEN_ISSUER, value: {{ $config.jwtTokenConfiguration.jwtissuer | quote }}}
      - {name: TOKEN_KEY_ID, value: {{ $config.jwtTokenConfiguration.keyId | quote }}}
      - {name: ADMIN_NAME, value: {{ $admin | quote }}}
      - {name: ADMIN_EMAIL, value: {{ printf "%s@%s" $admin $config.authorizer.principalDomain | quote }}}
      - {name: BOT_NAME, value: {{ .Values.ingestionBot.botName | quote }}}
      - {name: SECRET_NAME, value: {{ .Values.ingestionBot.secretName | quote }}}
      - {name: SECRET_KEY, value: {{ .Values.ingestionBot.secretKey | quote }}}
      - name: POD_NAMESPACE
        valueFrom:
          fieldRef: {fieldPath: metadata.namespace}
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities: {drop: [ALL]}
    resources:
      requests: {cpu: 10m}
      limits: {memory: 128Mi}
    volumeMounts:
      - {name: sync, mountPath: /sync, readOnly: true}
      - {name: signing-keys, mountPath: /etc/openmetadata/keys, readOnly: true}
volumes:
  - name: sync
    configMap:
      name: ingestion-bot-sync
  - name: signing-keys
    secret:
      secretName: openmetadata-signing-keys
      items:
        - {key: private_key.der, path: private_key.der}
{{- end -}}
