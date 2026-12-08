# terraform/main.tf — AWS Foundation adapted for Learner Lab (LabRole + no NAT Gateway)
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket         = "shopops-tf-state-858956930459"
    key            = "shopops/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "shopops-tf-locks"
    encrypt        = true
  }
}

provider "aws" {
  region = "us-east-1"
}

data "aws_iam_role" "lab_role" {
  name = "LabRole"
}

data "aws_availability_zones" "available" {
  state = "available"
}

# -----------------------------------------------------------------------------
# VPC & Public Subnets (No NAT Gateway to save ~$35/month in Learner Lab)
# -----------------------------------------------------------------------------
resource "aws_vpc" "shopops" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "shopops-vpc"
  }
}

resource "aws_internet_gateway" "shopops" {
  vpc_id = aws_vpc.shopops.id

  tags = {
    Name = "shopops-igw"
  }
}

resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.shopops.id
  cidr_block              = cidrsubnet("10.0.0.0/16", 8, count.index + 1)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name                                   = "shopops-public-${count.index + 1}"
    "kubernetes.io/role/elb"               = "1"
    "kubernetes.io/cluster/eks-shopops"    = "shared"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.shopops.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.shopops.id
  }

  tags = {
    Name = "shopops-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# -----------------------------------------------------------------------------
# ECR Repositories
# -----------------------------------------------------------------------------
resource "aws_ecr_repository" "services" {
  for_each     = toset(["retail-ui", "retail-cart", "retail-catalog", "retail-orders", "retail-checkout"])
  name         = each.value
  force_delete = true
}

# -----------------------------------------------------------------------------
# DynamoDB Tables (Carts & Incidents)
# -----------------------------------------------------------------------------
resource "aws_dynamodb_table" "carts" {
  name         = "shopops-carts"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  attribute {
    name = "customerId"
    type = "S"
  }

  global_secondary_index {
    name            = "idx_global_customerId"
    hash_key        = "customerId"
    projection_type = "ALL"
  }
}

resource "aws_dynamodb_table" "incidents" {
  name         = "shopops-incidents"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }
}

# -----------------------------------------------------------------------------
# Amazon EKS Cluster & Managed Node Group (LabRole)
# -----------------------------------------------------------------------------
resource "aws_eks_cluster" "shopops" {
  name     = "eks-shopops"
  role_arn = data.aws_iam_role.lab_role.arn
  version  = "1.35"

  vpc_config {
    subnet_ids             = aws_subnet.public[*].id
    endpoint_public_access = true
  }

  depends_on = [aws_route_table_association.public]
}

resource "aws_eks_node_group" "workers" {
  cluster_name    = aws_eks_cluster.shopops.name
  node_group_name = "shopops-workers"
  node_role_arn   = data.aws_iam_role.lab_role.arn
  subnet_ids      = aws_subnet.public[*].id
  instance_types  = ["t3.medium"]

  scaling_config {
    desired_size = 2
    max_size     = 3
    min_size     = 1
  }

  depends_on = [aws_eks_cluster.shopops]
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name = aws_eks_cluster.shopops.name
  addon_name   = "aws-ebs-csi-driver"

  depends_on = [aws_eks_node_group.workers]
}

# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------
output "vpc_id" {
  value = aws_vpc.shopops.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "eks_cluster_name" {
  value = aws_eks_cluster.shopops.name
}

output "eks_cluster_endpoint" {
  value = aws_eks_cluster.shopops.endpoint
}

output "ecr_repository_urls" {
  value = { for k, v in aws_ecr_repository.services : k => v.repository_url }
}
