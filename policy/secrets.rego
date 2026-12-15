package main

import rego.v1

deny contains msg if {
	input.kind == "ClusterSecretStore"
	input.metadata.name != "doppler"
	not tenant_store(input)
	msg := sprintf("ClusterSecretStore %s: only the platform doppler store and doppler-<tenant> stores restricted to that tenant are allowed", [input.metadata.name])
}

tenant_store(store) if {
	tenant := trim_prefix(store.metadata.name, "doppler-")
	tenant != store.metadata.name
	count(store.spec.conditions) == 1
	condition := store.spec.conditions[0]
	not condition.namespaces
	not condition.namespaceRegexes
	condition.namespaceSelector.matchLabels["platform.phuchoang.sbs/tenant"] == tenant
	some expression in condition.namespaceSelector.matchExpressions
	expression.key == "kubernetes.io/metadata.name"
	expression.operator == "In"
}

deny contains msg if {
	input.kind == "SecretStore"
	sa := input.spec.provider.kubernetes.auth.serviceAccount
	object.get(sa, "namespace", input.metadata.namespace) != input.metadata.namespace
	msg := sprintf("SecretStore %s/%s: the kubernetes auth ServiceAccount must live in the store's namespace", [input.metadata.namespace, input.metadata.name])
}
