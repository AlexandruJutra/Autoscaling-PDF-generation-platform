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