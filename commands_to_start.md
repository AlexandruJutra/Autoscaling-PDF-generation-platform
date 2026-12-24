minikube start --cpus=4 --memory=8192 --driver=docker

sh port-forwards.sh
    kubectl port-forward -n invoicing svc/api 8000:8000 &
    kubectl port-forward -n invoicing svc/rabbitmq 15672:15672 &
    kubectl port-forward -n invoicing svc/mailpit 8025:8025 &
    kubectl port-forward -n invoicing svc/minio 9001:9001 &
    kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80 &
    kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090
    kubectl port-forward -n invoicing svc/rabbitmq 15692:15692 &

To test:
PS: Invoke-RestMethod -Method Post "http://localhost:8000/invoices/bulk?count=5&tenant=acme"
bash: curl -X POST "http://localhost:8000/invoices/bulk?count=5&tenant=acme"  


Docker build:
docker build -t api:0.1 k8s-invoice-platform/services/api
docker build -t pdf-worker:0.1 k8s-invoice-platform/services/pdf-worker
docker build -t email-worker:0.1 k8s-invoice-platform/services/email-worker

Transfer to minikube:
minikube image load --overwrite api:0.1
minikube image load --overwrite pdf-worker:0.1
minikube image load --overwrite email-worker:0.1

Restart the deployment:
kubectl rollout restart deployment/api -n invoicing
kubectl rollout restart deployment/pdf-worker -n invoicing
kubectl rollout restart deployment/email-worker -n invoicing


To enable RabbitMQ monitoring via Prometheus:
kubectl exec -n invoicing deploy/rabbitmq -- rabbitmq-plugins enable rabbitmq_prometheus