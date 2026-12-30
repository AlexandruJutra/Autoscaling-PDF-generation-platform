# Namespace must be "keda": the RabbitMQ NetworkPolicy allows AMQP only from that namespace.
resource "helm_release" "keda" {
  name             = "keda"
  repository       = "https://kedacore.github.io/charts"
  chart            = "keda"
  version          = var.keda_chart_version
  namespace        = "keda"
  create_namespace = true
}

resource "random_password" "grafana" {
  length  = 20
  special = false
}

# Release and namespace must both be "monitoring": the ServiceMonitor/PodMonitor in the app
# manifests use the label release=monitoring, and port-forwards.sh uses the monitoring-* service names.
resource "helm_release" "monitoring" {
  name             = "monitoring"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = var.kube_prometheus_stack_chart_version
  namespace        = "monitoring"
  create_namespace = true
  timeout          = 900

  values = [yamlencode({
    # Not used by this project; saves a pod and memory on the small nodes.
    alertmanager = { enabled = false }

    grafana = {
      adminPassword = random_password.grafana.result
    }

    prometheus = {
      prometheusSpec = {
        retention = "1d"
        resources = {
          requests = { cpu = "100m", memory = "512Mi" }
          limits   = { memory = "1Gi" }
        }
      }
    }
  })]
}
