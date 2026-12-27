variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "EKS cluster name (also used for the VPC)."
  type        = string
  default     = "invoice-platform"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version. null lets EKS pick its current default (always in standard support)."
  type        = string
  default     = null
}

variable "node_instance_types" {
  description = "Spot instance types for the node group. Several types of the same size improve Spot availability."
  type        = list(string)
  default     = ["t3.medium", "t3a.medium"]
}

variable "node_min_size" {
  type    = number
  default = 1
}

variable "node_desired_size" {
  type    = number
  default = 3
}

variable "node_max_size" {
  type    = number
  default = 4
}

variable "ci_role_arn" {
  description = "IAM role used by GitHub Actions (bootstrap output github_actions_role_arn). Gets cluster-admin."
  type        = string
}

variable "admin_principal_arns" {
  description = "Extra IAM user/role ARNs that get cluster-admin, e.g. your own user for local kubectl."
  type        = list(string)
  default     = []
}
