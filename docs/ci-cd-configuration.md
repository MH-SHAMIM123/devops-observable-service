# CI/CD configuration

The workflows are in `.github/workflows/ci.yml` and
`.github/workflows/cd.yml`. CI runs for every pull request and can also be
started manually. CD builds and publishes after a push to `main` and can be
started manually.

## GitHub repository variables

Configure these under **Settings → Secrets and variables → Actions → Variables**:

| Variable | Required | Example / source |
| --- | --- | --- |
| `AWS_DEPLOY_ENABLED` | For AWS deployments | Set to the literal string `true` to enable ECR publishing and EC2 deploy. Omit it or use `false` for GHCR-only publishing. |
| `AWS_REGION` | When AWS deploy is enabled | The Terraform environment region, e.g. `us-east-1`. |
| `AWS_ECR_REPOSITORY` | When AWS deploy is enabled | ECR repository name; Terraform default is `devops-observable-service-staging` (production uses `devops-observable-service-production`). |
| `AWS_INSTANCE_ID` | When AWS deploy is enabled | Terraform output `instance_id` for the target EC2 instance. |
| `AWS_CLOUDWATCH_LOG_GROUP` | When AWS deploy is enabled | Terraform output `cloudwatch_log_group_name`, e.g. `/aws/ec2/devops-observable-service-staging`. |

## GitHub repository secrets

When `AWS_DEPLOY_ENABLED` is `true`, configure:

| Secret | Source |
| --- | --- |
| `AWS_OIDC_ROLE_ARN` | Terraform output `github_actions_role_arn` after setting `create_github_oidc_role = true`. |

The CD workflow uses GitHub's OIDC token and short-lived AWS role credentials;
do not configure long-lived AWS access key secrets. Restrict the Terraform OIDC
trust to this repository and the `main` ref (or the precise ref used for
deployment). Grant the role only ECR push and SSM deployment permissions.

## Image tags and registry

The CD pipeline builds `linux/amd64` and `linux/arm64` images and publishes
`sha-<shortsha>`, `<package-version>`, and
`<package-version>-<shortsha>` tags to GHCR. When AWS deploy is enabled, it
publishes `sha-<shortsha>` and `<package-version>-<shortsha>` tags to ECR.
Terraform configures ECR tag immutability, so ECR tags remain commit-unique
without requiring additional ECR describe permissions to check stable tags.
Deployment uses the unique `<package-version>-<shortsha>` ECR tag.

CI uploads coverage and Trivy reports as workflow artifacts. The Trivy job
fails for any `CRITICAL` vulnerability in the built image.

## EC2 deployment and rollback

The deploy job targets the configured instance through AWS Systems Manager
RunShellScript; it does not use SSH. It records the running image, pulls and
starts the new image with the configured CloudWatch log group, and retries
`/health` up to ten times. If health verification fails, it restores the prior
image, verifies rollback health, and still exits non-zero so the workflow
reports the failed deployment.

The target must be an SSM-managed AL2023 instance with the Terraform instance
profile, Docker, AWS CLI, and `curl` available. The CloudWatch log group must
exist before deployment.
