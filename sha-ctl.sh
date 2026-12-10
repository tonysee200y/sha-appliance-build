#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-}"

stop_app() {
  if ! systemctl is-active --quiet csp.service; then
    echo "==> CSP platform is stopped (nothing running)."
    return 0
  fi

  echo "==> Stopping HACloud services..."
  kubectl scale deployment --all --replicas=0 -n hacloud 2>/dev/null || true

  echo "==> Stopping MSS application services..."
  kubectl scale deployment --all --replicas=0 -n mss 2>/dev/null || true
  kubectl scale statefulset mss-mss-server mss-metering --replicas=0 -n mss 2>/dev/null || true

  echo "==> Waiting 15s for MSS services to drain..."
  sleep 15

  echo "==> Stopping Cassandra..."
  kubectl scale statefulset cassandra --replicas=0 -n mss 2>/dev/null || true

  echo "==> Waiting for all SHA pods to terminate..."
  kubectl wait --for=delete pod --all -n hacloud --timeout=120s 2>/dev/null || true
  kubectl wait --for=delete pod --all -n mss --timeout=180s 2>/dev/null || true

  echo "==> Secure Host Access stopped cleanly (Kubernetes & Longhorn remain active)."
}

start_app() {
  if ! systemctl is-active --quiet csp.service; then
    echo "==> Starting CSP / Kubernetes platform (cspctl start)..."
    cspctl start
  fi

  echo "==> Waiting for Kubernetes API and node to become Ready..."
  until kubectl get nodes 2>/dev/null | grep -q " Ready"; do
    sleep 5
  done

  echo "==> Starting Cassandra and waiting for Ready..."
  kubectl scale statefulset cassandra --replicas=1 -n mss
  kubectl rollout status statefulset/cassandra -n mss --timeout=900s

  echo "==> Starting MSS services..."
  kubectl scale deployment --all --replicas=1 -n mss
  kubectl scale statefulset mss-mss-server mss-metering --replicas=1 -n mss

  echo "==> Starting HACloud services..."
  kubectl scale deployment --all --replicas=1 -n hacloud

  echo "==> Waiting for MSS and HACloud pods to become Ready..."
  for d in $(kubectl get deploy -n mss -o name); do
    kubectl rollout status "$d" -n mss --timeout=300s
  done
  kubectl rollout status statefulset/mss-mss-server -n mss --timeout=300s
  kubectl rollout status statefulset/mss-metering -n mss --timeout=300s

  for d in $(kubectl get deploy -n hacloud -o name); do
    kubectl rollout status "$d" -n hacloud --timeout=300s
  done

  echo "==> Secure Host Access started and Ready."
}

status_sha() {
  if ! systemctl is-active --quiet csp.service; then
    echo "=== CSP Platform ==="
    echo "CSP Service: STOPPED"
    return 0
  fi

  echo "=== CSP Cluster ==="
  cspctl status
  echo ""
  echo "=== MSS Pods ==="
  kubectl get pods -n mss
  echo ""
  echo "=== HACloud Pods ==="
  kubectl get pods -n hacloud
}

case "$ACTION" in
  stop)
    stop_app
    ;;
  stop-all)
    stop_app
    echo "==> Stopping CSP / Kubernetes platform (cspctl stop)..."
    cspctl stop
    echo "==> Full platform stopped cleanly."
    ;;
  start)
    start_app
    ;;
  restart)
    stop_app
    echo ""
    start_app
    ;;
  status)
    status_sha
    ;;
  *)
    echo "Usage: $(basename "$0") {start|stop|stop-all|restart|status}"
    exit 1
    ;;
esac



