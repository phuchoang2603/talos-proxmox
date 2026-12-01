data "doppler_secrets" "platform_dev" {
  project = local.doppler_project
  config  = doppler_environment.this["dev"].slug
}

locals {
  bucket_arn = "arn:aws:s3:::${minio_s3_bucket.platform.bucket}"

  object_actions = {
    read = ["s3:GetObject"]
    readwrite = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
      "s3:ListMultipartUploadParts",
      "s3:GetObjectTagging",
      "s3:PutObjectTagging",
    ]
  }

  workload_object_access = merge({
    for entry in concat(flatten([for tenant in local.tenants : try(tenant.objectAccess, [])]), local.platform_object_access) :
    "system:serviceaccount:${entry.namespace}:${entry.serviceAccount}" => entry
    }, {
    "substrate-snapshots" = { prefixes = ["substrate/"], mode = "readwrite" }
  })
}

resource "minio_s3_bucket" "platform" {
  bucket        = "platform-dev"
  acl           = "private"
  force_destroy = false
}

resource "minio_s3_bucket_versioning" "platform" {
  bucket = minio_s3_bucket.platform.bucket
  versioning_configuration {
    status = "Enabled"
  }
}

resource "minio_iam_user" "substrate_snapshots" {
  name = "substrate-snapshots"
}

resource "minio_iam_user_policy_attachment" "substrate_snapshots" {
  user_name   = minio_iam_user.substrate_snapshots.id
  policy_name = minio_iam_policy.workload["substrate-snapshots"].id
}

resource "doppler_secret" "substrate_snapshots_access_key_id" {
  project = doppler_project.this.name
  config  = doppler_environment.this["dev"].slug
  name    = "OBJECT_SUBSTRATE_ACCESS_KEY_ID"
  value   = minio_iam_user.substrate_snapshots.id
}

resource "doppler_secret" "substrate_snapshots_secret_access_key" {
  project = doppler_project.this.name
  config  = doppler_environment.this["dev"].slug
  name    = "OBJECT_SUBSTRATE_SECRET_ACCESS_KEY"
  value   = minio_iam_user.substrate_snapshots.secret
}

resource "minio_iam_policy" "workload" {
  for_each = local.workload_object_access
  name     = each.key
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation"]
        Resource = [local.bucket_arn]
      },
      {
        Effect    = "Allow"
        Action    = ["s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource  = [local.bucket_arn]
        Condition = { StringLike = { "s3:prefix" = flatten([for p in each.value.prefixes : [trimsuffix(p, "/"), "${trimsuffix(p, "/")}/*"]]) } }
      },
      {
        Effect   = "Allow"
        Action   = local.object_actions[each.value.mode]
        Resource = [for p in each.value.prefixes : "${local.bucket_arn}/${p}*"]
      },
    ]
  })
}
