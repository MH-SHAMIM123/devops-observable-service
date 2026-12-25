output "ecr_repository_url" {
  description = "URL of the immutable ECR repository for application images."
  value       = aws_ecr_repository.app.repository_url
}

output "app_image" {
  description = "Image configured for the EC2 instance."
  value       = local.app_image
}

output "instance_id" {
  description = "EC2 instance ID; use AWS Systems Manager Session Manager instead of SSH."
  value       = aws_instance.app.id
}

output "instance_public_ip" {
  description = "Public IPv4 address for the application on TCP/8080."
  value       = aws_instance.app.public_ip
}

output "application_url" {
  description = "HTTP URL for the application health and root endpoints."
  value       = "http://${aws_instance.app.public_ip}:8080"
}

output "security_group_id" {
  description = "Security group allowing only configured TCP/8080 ingress and outbound traffic."
  value       = aws_security_group.app.id
}

output "cloudwatch_log_group_name" {
  description = "CloudWatch Log Group receiving structured application stdout."
  value       = aws_cloudwatch_log_group.app.name
}

output "ec2_instance_profile_name" {
  description = "Instance profile providing scoped ECR, CloudWatch Logs, and SSM permissions."
  value       = aws_iam_instance_profile.app.name
}

output "github_actions_role_arn" {
  description = "Optional GitHub Actions OIDC role ARN; null unless create_github_oidc_role is true."
  value       = var.create_github_oidc_role ? aws_iam_role.github_actions[0].arn : null
}
