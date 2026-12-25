# Terraform S3 backend bootstrap

The state bucket must exist before `terraform init` can configure the S3 backend.
Use a unique bucket name that you own; do not put account IDs or credentials in
the repository. Run these commands with an administrative AWS identity in the
chosen account. For `us-east-1`, omit `--create-bucket-configuration`.

```powershell
$env:AWS_REGION = "us-east-1"
$env:STATE_BUCKET = "replace-with-your-unique-terraform-state-bucket"

aws s3api create-bucket --bucket $env:STATE_BUCKET --region $env:AWS_REGION
aws s3api put-public-access-block --bucket $env:STATE_BUCKET --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket $env:STATE_BUCKET --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket $env:STATE_BUCKET --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
```

For a region other than `us-east-1`, create the bucket with:

```powershell
aws s3api create-bucket --bucket $env:STATE_BUCKET --region $env:AWS_REGION --create-bucket-configuration LocationConstraint=$env:AWS_REGION
```

Copy `backend.hcl.example` to a local `backend.hcl`, substitute the bucket you
created, and keep that local file out of version control. The backend enables
S3 encryption and native S3 lockfiles (`use_lockfile = true`), supported by
Terraform 1.10 and later.
