variable "project_name" {
  description = "Short project identifier used in AWS resource names."
  type        = string
  default     = "devops-observable-service"

  validation {
    condition     = can(regex("^[a-zA-Z0-9-]+$", var.project_name))
    error_message = "project_name may contain only letters, numbers, and hyphens."
  }
}

variable "environment" {
  description = "Deployment environment."
  type        = string
  default     = "staging"

  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "aws_region" {
  description = "AWS region containing the default VPC and deployment resources."
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = "EC2 instance type; t3.micro is a small, Free-Tier-eligible option in supported regions."
  type        = string
  default     = "t3.micro"
}

variable "app_version" {
  description = "Image tag to deploy when app_image is not overridden."
  type        = string
  default     = "1.0.0"

  validation {
    condition     = can(regex("^[a-zA-Z0-9._-]+$", var.app_version))
    error_message = "app_version may contain only letters, numbers, periods, underscores, and hyphens."
  }
}

variable "app_image" {
  description = "Optional full ECR image URI override; defaults to this repository with app_version."
  type        = string
  default     = null
  nullable    = true

  validation {
    condition     = var.app_image == null || can(regex("^[a-zA-Z0-9][a-zA-Z0-9./:_-]*$", var.app_image))
    error_message = "app_image may contain only characters valid in a container image reference."
  }
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention in days."
  type        = number
  default     = 14

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a retention value supported by CloudWatch Logs."
  }
}

variable "ecr_images_to_retain" {
  description = "Maximum number of most recently pushed ECR images to retain."
  type        = number
  default     = 10

  validation {
    condition     = var.ecr_images_to_retain >= 1 && floor(var.ecr_images_to_retain) == var.ecr_images_to_retain
    error_message = "ecr_images_to_retain must be a positive whole number."
  }
}

variable "http_ingress_cidr_blocks" {
  description = "IPv4 CIDRs allowed to reach the application on TCP/8080. Restrict this for private deployments."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "create_github_oidc_role" {
  description = "Create an optional GitHub Actions OIDC role for ECR push and SSM deployment."
  type        = bool
  default     = false
}

variable "github_repository" {
  description = "GitHub owner/repository allowed to assume the optional OIDC role."
  type        = string
  default     = "MH-SHAMIM123/devops-observable-service"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must use owner/repository format."
  }
}

variable "github_ref" {
  description = "Exact Git ref allowed to assume the optional OIDC role."
  type        = string
  default     = "refs/heads/main"

  validation {
    condition     = can(regex("^refs/[A-Za-z0-9._/-]+$", var.github_ref))
    error_message = "github_ref must be a valid refs/... value."
  }
}

variable "github_oidc_thumbprint" {
  description = "Root CA thumbprint for token.actions.githubusercontent.com, used only when GitHub OIDC is enabled."
  type        = string
  default     = "6938fd4d98bab03faadb97b34396831e3780aea1"

  validation {
    condition     = can(regex("^[A-Fa-f0-9]{40}$", var.github_oidc_thumbprint))
    error_message = "github_oidc_thumbprint must be a 40-character SHA-1 thumbprint."
  }
}
