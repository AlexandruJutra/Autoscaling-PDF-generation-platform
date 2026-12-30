# Namespace and secret the app manifests expect (on Minikube these were created by hand).
resource "kubernetes_namespace_v1" "invoicing" {
  metadata {
    name = "invoicing"
  }
}

resource "random_password" "rabbit" {
  length  = 24
  special = false
}

resource "random_password" "minio" {
  length  = 24
  special = false
}

resource "kubernetes_secret_v1" "app_secrets" {
  metadata {
    name      = "app-secrets"
    namespace = kubernetes_namespace_v1.invoicing.metadata[0].name
  }

  data = {
    RABBIT_PASS = random_password.rabbit.result
    # "app" is the RABBITMQ_DEFAULT_USER in k8s-invoice-platform/k8s/00-infra.yaml.
    # Fully qualified host: KEDA reads this same URL from its own "keda" namespace.
    RABBIT_URL = "amqp://app:${random_password.rabbit.result}@rabbitmq.invoicing.svc.cluster.local:5672/"
    MINIO_USER = "invoice-admin"
    MINIO_PASS = random_password.minio.result
  }
}
