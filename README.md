# Step-by-step guide: Invoice PDF + Email platform on Minikube

An event-driven platform where a job queue triggers custom PDF invoice generation per tenant, then sends each PDF by email over SMTP. Workers autoscale from 0 to N with KEDA based on queue length.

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
- **pdf-worker:** renders an HTML template per tenant into a PDF and stores it in MinIO. Then it queues an email job.
- **email-worker:** fetches the PDF and sends it over SMTP.
- **Mailpit:** a fake SMTP server with a web UI (maintained replacement for MailHog).
- **KEDA:** scales each worker from 0 to N based on its queue.

---

## Step 0: Prerequisites

Install Docker Desktop, `minikube`, `kubectl`, `helm`, and Python 3.12. Check them:

```powershell
docker version; minikube version; kubectl version --client; helm version
```

## Step 1: Start Minikube

```powershell
minikube start --cpus=4 --memory=8192 --driver=docker
minikube addons enable metrics-server
kubectl get nodes
```

**Concept:** the cluster is a local VM or container that runs your pods.

## Step 2: Create the repo structure

```
k8s-invoice-platform/
  services/
    api/           main.py, requirements.txt, Dockerfile
    pdf-worker/    worker.py, templates/invoice.html, requirements.txt, Dockerfile
    email-worker/  worker.py, requirements.txt, Dockerfile
  k8s/
    00-infra.yaml
    10-apps.yaml
    20-keda.yaml
  loadtest/
  README.md
```

Run `git init` and add a `.gitignore`.

## Step 3: Deploy the infrastructure (RabbitMQ, MinIO, Mailpit)

First create the secret imperatively, so no passwords end up in Git:

```powershell
kubectl create namespace invoicing
kubectl create secret generic app-secrets -n invoicing `
  --from-literal=RABBIT_PASS=changeme123 `
  --from-literal=RABBIT_URL=amqp://app:changeme123@rabbitmq:5672/ `
  --from-literal=MINIO_USER=minioadmin `
  --from-literal=MINIO_PASS=minioadmin123
```

`k8s/00-infra.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata: {name: rabbitmq, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: rabbitmq}}
  template:
    metadata: {labels: {app: rabbitmq}}
    spec:
      containers:
      - name: rabbitmq
        image: rabbitmq:3.13-management
        ports: [{containerPort: 5672}, {containerPort: 15672}]
        env:
        - {name: RABBITMQ_DEFAULT_USER, value: app}
        - name: RABBITMQ_DEFAULT_PASS
          valueFrom: {secretKeyRef: {name: app-secrets, key: RABBIT_PASS}}
        resources: {requests: {cpu: 100m, memory: 256Mi}, limits: {memory: 512Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: rabbitmq, namespace: invoicing}
spec:
  selector: {app: rabbitmq}
  ports: [{name: amqp, port: 5672}, {name: ui, port: 15672}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: minio, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: minio}}
  template:
    metadata: {labels: {app: minio}}
    spec:
      containers:
      - name: minio
        image: minio/minio:latest
        args: ["server", "/data", "--console-address", ":9001"]
        ports: [{containerPort: 9000}, {containerPort: 9001}]
        env:
        - name: MINIO_ROOT_USER
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_USER}}
        - name: MINIO_ROOT_PASSWORD
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_PASS}}
        resources: {requests: {cpu: 50m, memory: 128Mi}, limits: {memory: 512Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: minio, namespace: invoicing}
spec:
  selector: {app: minio}
  ports: [{name: api, port: 9000}, {name: console, port: 9001}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: mailpit, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: mailpit}}
  template:
    metadata: {labels: {app: mailpit}}
    spec:
      containers:
      - name: mailpit
        image: axllent/mailpit:latest
        ports: [{containerPort: 1025}, {containerPort: 8025}]
        resources: {requests: {cpu: 25m, memory: 32Mi}, limits: {memory: 128Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: mailpit, namespace: invoicing}
spec:
  selector: {app: mailpit}
  ports: [{name: smtp, port: 1025}, {name: ui, port: 8025}]
```

Apply it and check the UIs (each `port-forward` needs its own terminal):

```powershell
kubectl apply -f k8s/00-infra.yaml
kubectl get pods -n invoicing
kubectl port-forward -n invoicing svc/rabbitmq 15672:15672   # user: app
kubectl port-forward -n invoicing svc/mailpit 8025:8025
kubectl port-forward -n invoicing svc/minio 9001:9001
```

**Concepts:** Deployments, Services (cluster DNS such as `rabbitmq`), Secrets, resource requests and limits.

**Note:** these use no persistent volumes, so data is lost on pod restart. That is fine for a lab.

## Step 4: Build the PDF worker

`services/pdf-worker/templates/invoice.html`:

```html
<html><head><style>
  body { font-family: sans-serif; padding: 40px; }
  h1 { color: {{ brand_color }}; }
  table { width: 100%; border-collapse: collapse; margin-top: 20px; }
  th, td { border-bottom: 1px solid #ddd; padding: 8px; text-align: left; }
  .total { font-size: 1.4em; text-align: right; margin-top: 20px; }
</style></head><body>
  <h1>{{ tenant|upper }} - Invoice #{{ invoice_id }}</h1>
  <p>Billed to: {{ customer_name }}</p>
  <table>
    <tr><th>Description</th><th>Qty</th><th>Price</th></tr>
    {% for i in items %}<tr><td>{{ i.description }}</td><td>{{ i.qty }}</td><td>${{ "%.2f"|format(i.price) }}</td></tr>{% endfor %}
  </table>
  <p class="total">Total: ${{ "%.2f"|format(total) }}</p>
</body></html>
```

The `brand_color` variable is what makes each PDF "custom per tenant".

`services/pdf-worker/worker.py`:

```python
import json, os
import boto3, pika
from jinja2 import Environment, FileSystemLoader
from weasyprint import HTML

RABBIT_URL = os.environ["RABBIT_URL"]
BUCKET = "invoices"
BRANDS = {"acme": "#1a73e8", "globex": "#d93025", "initech": "#188038"}

s3 = boto3.client(
    "s3",
    endpoint_url=os.environ["MINIO_ENDPOINT"],
    aws_access_key_id=os.environ["MINIO_USER"],
    aws_secret_access_key=os.environ["MINIO_PASS"],
)
env = Environment(
    loader=FileSystemLoader("templates"),
    autoescape=True,  # prevents HTML injection from customer-supplied data
)
template = env.get_template("invoice.html")


def declare_queues(ch):
    for q in ("invoices", "emails"):
        ch.queue_declare(f"{q}.dlq", durable=True)
        ch.queue_declare(q, durable=True, arguments={
            "x-dead-letter-exchange": "",
            "x-dead-letter-routing-key": f"{q}.dlq",
        })


def handle(ch, method, props, body):
    try:
        job = json.loads(body)
        total = sum(i["qty"] * i["price"] for i in job["items"])
        html = template.render(**job, total=total,
                               brand_color=BRANDS.get(job["tenant"], "#333"))
        pdf = HTML(string=html).write_pdf()
        key = f'{job["tenant"]}/invoice-{job["invoice_id"]}.pdf'
        s3.put_object(Bucket=BUCKET, Key=key, Body=pdf, ContentType="application/pdf")
        ch.basic_publish("", "emails", json.dumps({
            "to": job["email"], "tenant": job["tenant"],
            "invoice_id": job["invoice_id"], "pdf_key": key,
        }), pika.BasicProperties(delivery_mode=2))
        ch.basic_ack(method.delivery_tag)
    except Exception as e:
        print("job failed:", e, flush=True)
        ch.basic_nack(method.delivery_tag, requeue=False)  # goes to invoices.dlq


def main():
    try:
        s3.create_bucket(Bucket=BUCKET)
    except s3.exceptions.BucketAlreadyOwnedByYou:
        pass
    conn = pika.BlockingConnection(pika.URLParameters(RABBIT_URL))
    ch = conn.channel()
    declare_queues(ch)
    ch.basic_qos(prefetch_count=1)  # one job at a time per worker
    ch.basic_consume("invoices", handle)
    print("pdf-worker ready", flush=True)
    ch.start_consuming()


if __name__ == "__main__":
    main()
```

`services/pdf-worker/requirements.txt`:

```
pika==1.3.2
boto3
jinja2
weasyprint
```

`services/pdf-worker/Dockerfile`:

```dockerfile
FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    libpango-1.0-0 libpangoft2-1.0-0 libharfbuzz-subset0 fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m app
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
USER app
CMD ["python", "-u", "worker.py"]
```

**Concepts:** message acknowledgements, `prefetch_count`, dead-letter queues, running as non-root.

## Step 5: Build the email worker

`services/email-worker/worker.py`:

```python
import json, os, smtplib
from email.message import EmailMessage
import boto3, pika

RABBIT_URL = os.environ["RABBIT_URL"]
SMTP_HOST = os.environ.get("SMTP_HOST", "mailpit")
SMTP_PORT = int(os.environ.get("SMTP_PORT", "1025"))

s3 = boto3.client(
    "s3",
    endpoint_url=os.environ["MINIO_ENDPOINT"],
    aws_access_key_id=os.environ["MINIO_USER"],
    aws_secret_access_key=os.environ["MINIO_PASS"],
)


def declare_queues(ch):
    for q in ("invoices", "emails"):
        ch.queue_declare(f"{q}.dlq", durable=True)
        ch.queue_declare(q, durable=True, arguments={
            "x-dead-letter-exchange": "",
            "x-dead-letter-routing-key": f"{q}.dlq",
        })


def handle(ch, method, props, body):
    try:
        job = json.loads(body)
        pdf = s3.get_object(Bucket="invoices", Key=job["pdf_key"])["Body"].read()
        msg = EmailMessage()
        msg["From"] = f'billing@{job["tenant"]}.example.test'
        msg["To"] = job["to"]
        msg["Subject"] = f'Your invoice #{job["invoice_id"]}'
        msg.set_content("Hello,\n\nYour invoice is attached.\n")
        msg.add_attachment(pdf, maintype="application", subtype="pdf",
                           filename=f'invoice-{job["invoice_id"]}.pdf')
        with smtplib.SMTP(SMTP_HOST, SMTP_PORT, timeout=10) as smtp:
            smtp.send_message(msg)
        ch.basic_ack(method.delivery_tag)
    except Exception as e:
        print("email failed:", e, flush=True)
        ch.basic_nack(method.delivery_tag, requeue=False)


conn = pika.BlockingConnection(pika.URLParameters(RABBIT_URL))
ch = conn.channel()
declare_queues(ch)
ch.basic_qos(prefetch_count=5)
ch.basic_consume("emails", handle)
print("email-worker ready", flush=True)
ch.start_consuming()
```

`services/email-worker/requirements.txt`:

```
pika==1.3.2
boto3
```

`services/email-worker/Dockerfile`:

```dockerfile
FROM python:3.12-slim
RUN useradd -m app
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
USER app
CMD ["python", "-u", "worker.py"]
```

## Step 6: Build the API (producer)

`services/api/main.py`:

```python
import json, os, random
import pika
from fastapi import FastAPI, Query

app = FastAPI()
RABBIT_URL = os.environ["RABBIT_URL"]
TENANTS = ["acme", "globex", "initech"]


def declare_queues(ch):
    for q in ("invoices", "emails"):
        ch.queue_declare(f"{q}.dlq", durable=True)
        ch.queue_declare(q, durable=True, arguments={
            "x-dead-letter-exchange": "",
            "x-dead-letter-routing-key": f"{q}.dlq",
        })


def publish(jobs):
    conn = pika.BlockingConnection(pika.URLParameters(RABBIT_URL))
    ch = conn.channel()
    declare_queues(ch)
    for j in jobs:
        ch.basic_publish("", "invoices", json.dumps(j),
                         pika.BasicProperties(delivery_mode=2))
    conn.close()


def fake_invoice(n, tenant):
    return {
        "invoice_id": n, "tenant": tenant,
        "customer_name": f"Customer {n}",
        "email": f"customer{n}@{tenant}.example.test",
        "items": [{"description": f"Service {k}", "qty": random.randint(1, 5),
                   "price": round(random.uniform(10, 500), 2)}
                  for k in range(random.randint(2, 8))],
    }


@app.get("/healthz")
def health():
    return {"ok": True}


@app.post("/invoices/bulk")
def bulk(count: int = Query(100, ge=1, le=20000), tenant: str = "acme"):
    publish([fake_invoice(random.randint(1, 10**9), tenant) for _ in range(count)])
    return {"queued": count}
```

`services/api/requirements.txt`:

```
fastapi
uvicorn
pika==1.3.2
```

`services/api/Dockerfile`:

```dockerfile
FROM python:3.12-slim
RUN useradd -m app
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
USER app
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
```

## Step 7: Build the images inside Minikube

This makes Minikube's Docker daemon see your local images, so no registry is needed:

```powershell
eval $(minikube -p minikube docker-env)
docker build -t api:0.1 services/api
docker build -t pdf-worker:0.1 services/pdf-worker
docker build -t email-worker:0.1 services/email-worker
```

Use explicit tags (never `latest`) together with `imagePullPolicy: IfNotPresent`.

## Step 8: Deploy the apps

`k8s/10-apps.yaml`:

```yaml
apiVersion: v1
kind: ConfigMap
metadata: {name: app-config, namespace: invoicing}
data:
  MINIO_ENDPOINT: http://minio:9000
  SMTP_HOST: mailpit
  SMTP_PORT: "1025"
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: api, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: api}}
  template:
    metadata: {labels: {app: api}}
    spec:
      containers:
      - name: api
        image: api:0.1
        imagePullPolicy: IfNotPresent
        ports: [{containerPort: 8000}]
        env:
        - name: RABBIT_URL
          valueFrom: {secretKeyRef: {name: app-secrets, key: RABBIT_URL}}
        readinessProbe: {httpGet: {path: /healthz, port: 8000}}
        resources: {requests: {cpu: 50m, memory: 64Mi}, limits: {memory: 256Mi}}
---
apiVersion: v1
kind: Service
metadata: {name: api, namespace: invoicing}
spec:
  selector: {app: api}
  ports: [{port: 8000}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: pdf-worker, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: pdf-worker}}
  template:
    metadata: {labels: {app: pdf-worker}}
    spec:
      terminationGracePeriodSeconds: 30
      containers:
      - name: pdf-worker
        image: pdf-worker:0.1
        imagePullPolicy: IfNotPresent
        envFrom: [{configMapRef: {name: app-config}}]
        env:
        - name: RABBIT_URL
          valueFrom: {secretKeyRef: {name: app-secrets, key: RABBIT_URL}}
        - name: MINIO_USER
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_USER}}
        - name: MINIO_PASS
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_PASS}}
        resources: {requests: {cpu: 200m, memory: 256Mi}, limits: {cpu: 500m, memory: 512Mi}}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: email-worker, namespace: invoicing}
spec:
  replicas: 1
  selector: {matchLabels: {app: email-worker}}
  template:
    metadata: {labels: {app: email-worker}}
    spec:
      containers:
      - name: email-worker
        image: email-worker:0.1
        imagePullPolicy: IfNotPresent
        envFrom: [{configMapRef: {name: app-config}}]
        env:
        - name: RABBIT_URL
          valueFrom: {secretKeyRef: {name: app-secrets, key: RABBIT_URL}}
        - name: MINIO_USER
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_USER}}
        - name: MINIO_PASS
          valueFrom: {secretKeyRef: {name: app-secrets, key: MINIO_PASS}}
        resources: {requests: {cpu: 50m, memory: 64Mi}, limits: {memory: 128Mi}}
```

```powershell
kubectl apply -f k8s/10-apps.yaml
kubectl get pods -n invoicing
kubectl logs -n invoicing deploy/pdf-worker
```

**Concepts:** ConfigMap vs Secret, probes, `envFrom`, reading logs.

## Step 9: Test end to end (no autoscaling yet)

```powershell
kubectl port-forward -n invoicing svc/api 8000:8000
# in another terminal:
Invoke-RestMethod -Method Post "http://localhost:8000/invoices/bulk?count=5&tenant=acme"
```

Open Mailpit at http://localhost:8025. You should see 5 emails with PDF attachments, and the PDFs should use the tenant's brand color. Try `tenant=globex` as well.

If it fails, work backwards: Mailpit UI, then `email-worker` logs, then the `emails` queue in the RabbitMQ UI, then `pdf-worker` logs, then the `invoices` queue.

## Step 10: Add KEDA autoscaling

```powershell
helm repo add kedacore https://kedacore.github.io/charts
helm repo update
helm install keda kedacore/keda -n keda --create-namespace
kubectl get pods -n keda
```

`k8s/20-keda.yaml`:

```yaml
apiVersion: keda.sh/v1alpha1
kind: TriggerAuthentication
metadata: {name: rabbit-auth, namespace: invoicing}
spec:
  secretTargetRef:
  - {parameter: host, name: app-secrets, key: RABBIT_URL}
---
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata: {name: pdf-worker, namespace: invoicing}
spec:
  scaleTargetRef: {name: pdf-worker}
  minReplicaCount: 0
  maxReplicaCount: 6
  pollingInterval: 5
  cooldownPeriod: 60
  triggers:
  - type: rabbitmq
    authenticationRef: {name: rabbit-auth}
    metadata: {protocol: amqp, queueName: invoices, mode: QueueLength, value: "10"}
---
apiVersion: keda.sh/v1alpha1
kind: ScaledObject
metadata: {name: email-worker, namespace: invoicing}
spec:
  scaleTargetRef: {name: email-worker}
  minReplicaCount: 0
  maxReplicaCount: 4
  pollingInterval: 5
  cooldownPeriod: 60
  triggers:
  - type: rabbitmq
    authenticationRef: {name: rabbit-auth}
    metadata: {protocol: amqp, queueName: emails, mode: QueueLength, value: "50"}
```

```powershell
kubectl apply -f k8s/20-keda.yaml
kubectl get scaledobject -n invoicing
kubectl get pods -n invoicing -w
```

With an empty queue, both workers should go to 0 pods after the cooldown. `value: "10"` means about 1 replica per 10 queued messages.

## Step 11: Load test and benchmark

```powershell
Invoke-RestMethod -Method Post "http://localhost:8000/invoices/bulk?count=2000&tenant=acme"
kubectl get pods -n invoicing -w
kubectl get hpa -n invoicing
```

Run these scenarios and record the results in a table:

| Scenario | Config | Time to drain 2000 jobs | Peak pods | Idle pods |
|---|---|---|---|---|
| Fixed | 1 replica, no KEDA | ? | 1 | 1 |
| Fixed | 5 replicas, no KEDA | ? | 5 | 5 |
| KEDA | min 0, max 6 | ? | ? | 0 |

Also measure:

- **Cold start:** the time from the first message arriving at a scaled-to-zero worker to the first email.
- **Mixed tenants:** run the three tenants in parallel.
- **Failure:** stop Mailpit (`kubectl scale deploy/mailpit --replicas=0 -n invoicing`) and watch the `emails` queue grow. The email workers send `nack` and messages land in `emails.dlq`. Restart Mailpit and observe the recovery.

## Step 12: Observability

Install kube-prometheus-stack, which needs about 2GB RAM. Optionally stop the other workloads while testing:

```powershell
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install monitoring prometheus-community/kube-prometheus-stack -n monitoring --create-namespace
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80
```

Build one Grafana dashboard with:

- Pod replica counts per deployment (`kube_deployment_status_replicas`)
- Queue depth (enable the RabbitMQ Prometheus plugin and add a ServiceMonitor)
- Job latency: both workers expose an `invoice_job_duration_seconds` histogram (labels `queue`, `status`) on port 9100, scraped by the `workers` PodMonitor. Example p95: `histogram_quantile(0.95, sum by (le, queue) (rate(invoice_job_duration_seconds_bucket[5m])))`
- Jobs processed per tenant (a counter labelled `tenant`)

## Step 13: Hardening

1. **Graceful shutdown:** on SIGTERM, finish the current job before exiting. `terminationGracePeriodSeconds` is already set.
2. **Idempotency:** if a job is redelivered, the PDF key is deterministic, so it overwrites safely. Consider skipping the email if it was already sent.
3. **Quotas:** add a `ResourceQuota` on the `invoicing` namespace and a `PodDisruptionBudget`.
4. **NetworkPolicies:** `k8s/30-network-policies.yaml` allows AMQP (5672) to RabbitMQ only from the API, the workers, and KEDA, plus metrics (15692) from the `monitoring` namespace. Only the email worker can reach Mailpit SMTP (1025). Minikube's default CNI ignores NetworkPolicies, so recreate the cluster with Calico first: `minikube delete; minikube start --cpus=4 --memory=8192 --driver=docker --cni=calico`. Then `kubectl apply -f k8s/30-network-policies.yaml`. Port-forwards to the UIs keep working.
5. **Security context:** `runAsNonRoot: true`, `readOnlyRootFilesystem: true`, and `allowPrivilegeEscalation: false`. WeasyPrint may need a writable `/tmp` through an `emptyDir`.
6. **Dead-letter handling:** document how to inspect and replay `*.dlq`.

## Step 14: Portfolio polish

- README with the architecture diagram above, a "why KEDA instead of HPA" section, and your benchmark table with charts.
- A 2-3 minute demo recording showing a flood of messages, pods scaling up in `kubectl get pods -w`, emails arriving in Mailpit, and scaling back to 0.
- A GitHub Actions workflow that builds the images, lints the manifests (`kubeconform`), and scans with Trivy. Run end-to-end tests in a `kind` cluster, since a hosted runner can't reach your Minikube.
- A "Next steps" section: swap RabbitMQ for SQS, MinIO for S3, and Mailpit for SES on EKS, using Terraform.

## Suggested order

| Phase | Steps | Result |
|---|---|---|
| 1 | 0-3 | Infra running, UIs reachable |
| 2 | 4-9 | The full flow works with fixed replicas |
| 3 | 10-11 | Autoscaling plus benchmark data |
| 4 | 12-14 | Monitoring, security, and docs |
