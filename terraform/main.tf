locals {
  resource_prefix = "${var.project_name}-${var.environment}"
  repository_name = local.resource_prefix
  log_group_name  = "/aws/ec2/${local.resource_prefix}"
  app_image       = var.app_image != null ? var.app_image : "${aws_ecr_repository.app.repository_url}:${var.app_version}"
}

data "aws_caller_identity" "current" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# Resolve the current Amazon Linux 2023 AMI through AWS's public SSM parameter.
data "aws_ssm_parameter" "amazon_linux_2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

data "aws_ami" "amazon_linux_2023" {
  owners      = ["amazon"]
  most_recent = true

  filter {
    name   = "image-id"
    values = [data.aws_ssm_parameter.amazon_linux_2023_ami.value]
  }
}

resource "aws_ecr_repository" "app" {
  name                 = local.repository_name
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Retain only the most recently pushed images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = var.ecr_images_to_retain
      }
      action = {
        type = "expire"
      }
    }]
  })
}

resource "aws_security_group" "app" {
  name        = local.resource_prefix
  description = "HTTP application ingress only; administer instances through AWS Systems Manager Session Manager."
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP application traffic only"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = var.http_ingress_cidr_blocks
  }

  egress {
    description = "Required outbound access for ECR, CloudWatch Logs, SSM, and package installation"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = local.log_group_name
  retention_in_days = var.log_retention_days
}

resource "aws_instance" "app" {
  ami                         = data.aws_ami.amazon_linux_2023.id
  instance_type               = var.instance_type
  subnet_id                   = tolist(data.aws_subnets.default.ids)[0]
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = aws_iam_instance_profile.app.name
  associate_public_ip_address = true
  user_data_replace_on_change = true

  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    aws_region     = var.aws_region
    ecr_registry   = split("/", aws_ecr_repository.app.repository_url)[0]
    app_image      = local.app_image
    log_group_name = aws_cloudwatch_log_group.app.name
    environment    = var.environment
    app_version    = var.app_version
  })

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = {
    Name = local.resource_prefix
  }

  lifecycle {
    precondition {
      condition     = startswith(local.app_image, "${aws_ecr_repository.app.repository_url}:")
      error_message = "app_image must be a tagged image in the ECR repository created by this configuration."
    }
  }

  depends_on = [
    aws_iam_role_policy.app_runtime,
    aws_iam_role_policy_attachment.ssm_managed_instance_core,
    aws_ecr_lifecycle_policy.app,
  ]
}
