# AWS Terraform deployment

This configuration creates an immutable, scanned ECR repository; an EC2 app
instance in the default VPC; an HTTP-only TCP/8080 security group; an
instance-profile role scoped to that ECR repository and CloudWatch log group;
and an encrypted CloudWatch log group. There is no SSH ingress: administer the
instance with AWS Systems Manager Session Manager. The default HTTP CIDR is
public IPv4 (`0.0.0.0/0`); set `http_ingress_cidr_blocks` to trusted CIDRs when
public access is not intended.

The AL2023 instance installs Docker, pulls `app_image` (or the repository tag
selected by `app_version`), applies CPU/memory limits, and ships JSON stdout logs
to `/aws/ec2/<project>-<environment>`. The lifecycle policy retains only the
newest configured number of repository images.

## Remote state

Create and secure the S3 state bucket first using the instructions in
[`bootstrap/README.md`](bootstrap/README.md). Copy `backend.hcl.example` to
`backend.hcl` and set your unique bucket name and region.

## Plan and apply

The deployment uses a single EC2 instance and has no load balancer. On the first
deployment, create ECR before the instance, push the image, then apply the full
configuration:

```powershell
Set-Location terraform
Copy-Item backend.hcl.example backend.hcl
# Edit backend.hcl to set your unique bucket name.
terraform init -backend-config=backend.hcl
terraform apply -target=aws_ecr_repository.app -target=aws_ecr_lifecycle_policy.app -var-file=environments/staging.tfvars
$ECR_REPOSITORY_URL = terraform output -raw ecr_repository_url
$ECR_REGISTRY = $ECR_REPOSITORY_URL.Split("/")[0]
$ECR_IMAGE = "${ECR_REPOSITORY_URL}:1.0.0"
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin $ECR_REGISTRY
docker build --build-arg APP_VERSION=1.0.0 -t $ECR_IMAGE -f ..\Dockerfile ..
docker push $ECR_IMAGE
terraform plan -var-file=environments/staging.tfvars -out=staging.tfplan
terraform apply staging.tfplan
terraform output
```

For production, substitute `production.tfvars`, the production repository URL,
and `production.tfplan` in these commands. On later releases, push a new
immutable tag and pass its `app_version` (or a full `app_image`) to Terraform;
changing `user_data` replaces the instance.

Destroy the selected environment when it is no longer needed:

```powershell
terraform plan -destroy -var-file=environments/staging.tfvars -out=staging-destroy.tfplan
terraform apply staging-destroy.tfplan
```

The repository is retained on destroy unless explicitly removed separately
(`force_delete = false`); delete stored images and the repository only after
confirming they are no longer needed.

## Optional GitHub Actions OIDC

Set `create_github_oidc_role = true` and configure the repository/ref inputs to
create a trust restricted to that GitHub repository and ref. The optional role
can push images to this ECR repository and issue SSM commands to this instance;
it uses short-lived OIDC credentials and creates no static access keys.
