variable "region" {
  description = "AWS region of the cluster."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Name of the EKS cluster created by the aws/ layer."
  type        = string
  default     = "invoice-platform"
}

variable "keda_chart_version" {
  type    = string
  default = "2.21.2"
}

variable "kube_prometheus_stack_chart_version" {
  type    = string
  default = "96.11.0"
}
