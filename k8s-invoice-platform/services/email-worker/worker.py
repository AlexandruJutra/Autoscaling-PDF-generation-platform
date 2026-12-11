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