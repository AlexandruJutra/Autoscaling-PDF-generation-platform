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
    jobs = []
    for _ in range(count):
        invoice = fake_invoice(random.randint(1, 10**9), tenant)
        jobs.append(invoice)

    publish(jobs)
    return {"queued": count}