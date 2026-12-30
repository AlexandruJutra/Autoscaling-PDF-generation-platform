output "grafana_admin_password" {
  description = "Grafana login is admin / this password. Read it with: terraform output -raw grafana_admin_password"
  value       = random_password.grafana.result
  sensitive   = true
}
