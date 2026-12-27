# Autoscaling PDF Generation Platform

An event-driven invoicing platform running on Kubernetes (Minikube). A request to the API queues a job. A worker renders a per-tenant PDF invoice and stores it in object storage. A second worker emails the PDF to the customer. KEDA scales both workers **from 0 to N** based on queue length, so nothing runs when there is no work.

## Architecture

```mermaid
flowchart LR
    U[You / load test] -->|POST /invoices| API[api]
    API -->|job| Q1[(RabbitMQ: invoices)]
    Q1 --> PW[pdf-worker x0..N]
    PW -->|PDF| S3[(MinIO)]
    PW -->|job| Q2[(RabbitMQ: emails)]
    Q2 --> EW[email-worker x0..N]
    S3 --> EW
    EW -->|SMTP| M[Mailpit]
    K[KEDA] -.scales on queue length.-> PW
    K -.-> EW
```

- **api:** receives requests and publishes jobs.
- **pdf-worker:** renders an HTML template per tenant into a PDF, stores it in MinIO, then queues an email job.
- **email-worker:** fetches the PDF and sends it over SMTP.
- **RabbitMQ:** `invoices` and `emails` queues, each with a dead-letter queue (`*.dlq`) for failed jobs.
- **MinIO:** S3-compatible storage for the generated PDFs.
- **Mailpit:** a fake SMTP server with a web UI.
- **KEDA:** scales each worker from 0 to N based on its queue.
- **Prometheus + Grafana:** queue depth, job duration, and replica count.
- **NetworkPolicies:** only allowed services can reach RabbitMQ and Mailpit. A `bad-actor` pod tests this.

## In action

**RabbitMQ** buffers a burst of jobs. Workers drain the queues, and failed jobs go to the DLQs.

![RabbitMQ queues](docs/images/RabbitMQ-queues.png)

**MinIO** stores the PDFs per tenant (`invoices/acme/...`).

![MinIO bucket](docs/images/minio-bucket.png)

**Mailpit** receives one email per invoice with the PDF attached.

![Mailpit inbox](docs/images/Mailpit.png)

**Grafana** and **Prometheus**, installed with Helm, are used together for monitoring.

![Grafana dashboard](docs/images/grafana-dashboard.png)

1. **Top left – RabbitMQ invoices queue:** the number of jobs waiting in the `invoices` queue (`rabbitmq_queue_messages_ready`). Each spike is a load burst, and the falling slope shows the workers draining it.
2. **Top right – PDF-worker latency histogram:** the distribution of p95 PDF job durations (`invoice_job_duration_seconds`). Most jobs land in the lowest bucket, with a few slower outliers.
3. **Bottom left – Email-worker latency histogram:** the same view for the email worker. Sending an email is faster than rendering a PDF.
4. **Bottom right – PDF-worker pod count:** the pdf-worker replica count (`kube_deployment_status_replicas`). It rises with the queue and drops back to 0 when the queue is empty.

**Scale to zero.** Once the queues are empty, the worker pods disappear, and only the infrastructure keeps running.

![Worker pods vanishing](docs/images/Running-pods-vanish.gif)

## Quick start

See [commands_to_start.md](commands_to_start.md) for build, deploy, and port-forward commands. Then trigger a load:

```bash
curl -X POST "http://localhost:8000/invoices/bulk?count=500&tenant=acme"
```

Manifests are in [k8s-invoice-platform/k8s](k8s-invoice-platform/k8s), and service code is in [k8s-invoice-platform/services](k8s-invoice-platform/services).

## Running on AWS

The platform also runs on EKS with Spot nodes, provisioned with Terraform and deployed by GitHub Actions. See [infra/README.md](infra/README.md).
