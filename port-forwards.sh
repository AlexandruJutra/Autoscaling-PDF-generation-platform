#!/usr/bin/env sh

pids=""

cleanup() {
    for pid in $pids; do
        kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
}

trap cleanup INT TERM EXIT

kubectl port-forward -n invoicing svc/api 8000:8000 &
pids="$pids $!"
kubectl port-forward -n invoicing svc/rabbitmq 15672:15672 &
pids="$pids $!"
kubectl port-forward -n invoicing svc/mailpit 8025:8025 &
pids="$pids $!"
kubectl port-forward -n invoicing svc/minio 9001:9001 &
pids="$pids $!"
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80 &
pids="$pids $!"
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090 &
pids="$pids $!"
kubectl port-forward -n invoicing svc/rabbitmq 15692:15692 &
pids="$pids $!"

wait
