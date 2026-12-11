minikube start --cpus=4 --memory=8192 --driver=docker

kubectl port-forward -n invoicing svc/api 8000:8000 &
kubectl port-forward -n invoicing svc/rabbitmq 15672:15672 &
kubectl port-forward -n invoicing svc/mailpit 8025:8025 &
kubectl port-forward -n invoicing svc/minio 9001:9001 &


To test:
PS: Invoke-RestMethod -Method Post "http://localhost:8000/invoices/bulk?count=5&tenant=acme"
bash: curl -X POST "http://localhost:8000/invoices/bulk?count=5&tenant=acme"  