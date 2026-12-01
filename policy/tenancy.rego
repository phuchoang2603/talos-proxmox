package main

import rego.v1

deny contains msg if {
	input.kind == "AppProject"
	object.get(input.metadata, ["labels", "platform.phuchoang.sbs/tenant"], "") != ""
	count(object.get(input.spec, "clusterResourceWhitelist", [])) > 0
	msg := sprintf("AppProject %s: tenant projects must not allow cluster-scoped resources", [input.metadata.name])
}

deny contains msg if {
	input.kind == "Namespace"
	object.get(input.metadata, ["labels", "platform.phuchoang.sbs/tenant"], "") != ""
	input.metadata.labels["pod-security.kubernetes.io/enforce"] == "privileged"
	not endswith(input.metadata.name, "-agents")
	msg := sprintf("Namespace %s: only the agents namespace of a tenant may use privileged Pod Security", [input.metadata.name])
}

deny contains msg if {
	input.kind == "Namespace"
	object.get(input.metadata, ["labels", "platform.phuchoang.sbs/tenant"], "") != ""
	input.metadata.labels["pod-security.kubernetes.io/enforce"] == "privileged"
	object.get(input.metadata.labels, "istio.io/dataplane-mode", "none") != "none"
	msg := sprintf("Namespace %s: privileged tenant namespaces must stay outside the ambient mesh", [input.metadata.name])
}
