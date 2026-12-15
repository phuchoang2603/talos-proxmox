package postgres

import rego.v1

docs contains doc if {
	some file in input
	is_array(file.contents)
	some doc in file.contents
}

docs contains doc if {
	some file in input
	is_object(file.contents)
	doc := file.contents
}

clusters[name] := doc if {
	some doc in docs
	doc.kind == "Cluster"
	startswith(doc.apiVersion, "postgresql.cnpg.io/")
	name := doc.metadata.name
}

object_stores[name] := doc if {
	some doc in docs
	doc.kind == "ObjectStore"
	startswith(doc.apiVersion, "barmancloud.cnpg.io/")
	name := doc.metadata.name
}

registry := [doc |
	some doc in docs
	object.get(doc, "clusters", null) != null
	object.get(doc, "kind", null) == null
][0]

registered contains entry.name if some entry in registry.clusters

archiver(cluster) if {
	some plugin in object.get(cluster.spec, "plugins", [])
	plugin.name == "barman-cloud.cloudnative-pg.io"
	plugin.isWALArchiver == true
	plugin.parameters.barmanObjectName == cluster.metadata.name
}

identity_token(cluster) if {
	some source in object.get(object.get(cluster.spec, "projectedVolumeTemplate", {}), "sources", [])
	source.serviceAccountToken.audience == "sts.rustfs"
	source.serviceAccountToken.path == "object-identity/token"
}

deny contains msg if {
	some name, cluster in clusters
	not archiver(cluster)
	msg := sprintf("Cluster %s: needs the barman-cloud plugin with isWALArchiver and barmanObjectName %s", [name, name])
}

deny contains msg if {
	some name, cluster in clusters
	not identity_token(cluster)
	msg := sprintf("Cluster %s: needs a projected serviceAccountToken for audience sts.rustfs at object-identity/token", [name])
}

deny contains msg if {
	some name, _ in clusters
	not object_stores[name]
	msg := sprintf("Cluster %s: no ObjectStore named %s is rendered", [name, name])
}

deny contains msg if {
	some name, _ in clusters
	not registered[name]
	msg := sprintf("Cluster %s: missing from apps/postgres-backups.yaml, so it has no bucket policy", [name])
}

deny contains msg if {
	some name in registered
	not clusters[name]
	msg := sprintf("apps/postgres-backups.yaml lists %s, but no such Cluster is rendered", [name])
}

deny contains msg if {
	some name, store in object_stores
	not startswith(store.spec.configuration.destinationPath, sprintf("s3://%s/", [registry.bucket]))
	msg := sprintf("ObjectStore %s: destinationPath must be in the registry bucket %s", [name, registry.bucket])
}
