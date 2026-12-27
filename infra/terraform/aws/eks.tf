locals {
  cluster_admins = distinct(concat([var.ci_role_arn], var.admin_principal_arns))
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.31"

  name               = var.cluster_name
  kubernetes_version = var.kubernetes_version

  # Reached by GitHub Actions runners (dynamic IPs) and kubectl; IAM auth is still required.
  endpoint_public_access = true

  # Explicit admins instead of "whoever ran apply", so CI and local runs produce the same plan.
  enable_cluster_creator_admin_permissions = false
  access_entries = {
    for i, arn in local.cluster_admins : "admin-${i}" => {
      principal_arn = arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  # Cost guards: never drift into extended support ($0.60/h instead of $0.10/h),
  # no CloudWatch control-plane logs, no customer-managed KMS key ($1/month each).
  upgrade_policy              = { support_type = "STANDARD" }
  enabled_log_types           = []
  create_cloudwatch_log_group = false
  create_kms_key              = false
  encryption_config           = null

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnets

  addons = {
    vpc-cni = {
      before_compute = true
      # Needed so the NetworkPolicies in k8s-invoice-platform/k8s/30-network-policies.yaml are enforced.
      configuration_values = jsonencode({ enableNetworkPolicy = "true" })
    }
    kube-proxy = {}
    coredns    = {}
  }

  eks_managed_node_groups = {
    spot = {
      ami_type       = "AL2023_x86_64_STANDARD"
      capacity_type  = "SPOT"
      instance_types = var.node_instance_types

      min_size     = var.node_min_size
      desired_size = var.node_desired_size
      max_size     = var.node_max_size
    }
  }
}
