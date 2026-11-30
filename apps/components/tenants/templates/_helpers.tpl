{{- define "tenants.namespaces" -}}
{{- range .purposes }}{{ ternary $.id (printf "%s-%s" $.id .) (eq . "") }} {{ end -}}
{{- end -}}

{{- define "tenants.secretReader" -}}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ printf "%s-reader" .source }}
  namespace: {{ .consumer }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ printf "%s-%s-reader" .consumer .source }}
  namespace: {{ .source }}
rules:
  - apiGroups: [""]
    resources: [secrets]
    resourceNames: {{ toJson .secrets }}
    verbs: [get]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ printf "%s-%s-reader" .consumer .source }}
  namespace: {{ .source }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ printf "%s-%s-reader" .consumer .source }}
subjects:
  - kind: ServiceAccount
    name: {{ printf "%s-reader" .source }}
    namespace: {{ .consumer }}
{{- end -}}

{{- define "tenants.kubernetesStore" -}}
apiVersion: external-secrets.io/v1
kind: SecretStore
metadata:
  name: {{ .source }}
  namespace: {{ .consumer }}
spec:
  provider:
    kubernetes:
      remoteNamespace: {{ .source }}
      server:
        url: https://kubernetes.default.svc
        caProvider:
          type: ConfigMap
          name: kube-root-ca.crt
          key: ca.crt
      auth:
        serviceAccount:
          name: {{ printf "%s-reader" .source }}
          namespace: {{ .consumer }}
{{- end -}}
