#!/bin/bash
# ==============================================================================
# Aprovisionamiento del balanceador de base de datos HAProxy (Capa 3)
# ==============================================================================
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# Cargar variables de entorno eliminando posibles saltos CRLF
cargar_env() {
  set -a
  source <(sed 's/\r$//' "$1")
  set +a
}

if [[ -f /vagrant/.env ]]; then
  cargar_env /vagrant/.env
elif [[ -f /vagrant/.env.example ]]; then
  cargar_env /vagrant/.env.example
else
  echo "ERROR: No se encuentra .env ni .env.example en /vagrant" >&2
  exit 1
fi

# Mantener bloque gestionado en /etc/hosts de forma idempotente para ping por nombre
actualizar_hosts() {
  sed -i '/^# BEGIN PRACTICA-WP-HA$/,/^# END PRACTICA-WP-HA$/d' /etc/hosts
  cat >> /etc/hosts <<EOF
# BEGIN PRACTICA-WP-HA
${BALANCER_IP} ${BALANCER_HOST}
${BALANCER2_IP} ${BALANCER2_HOST}
${NFS_IP} ${NFS_HOST}
${WEB1_IP} ${WEB1_HOST}
${WEB2_IP} ${WEB2_HOST}
${HAPROXY_IP} ${HAPROXY_HOST}
${DB1_IP} ${DB1_HOST}
${DB2_IP} ${DB2_HOST}
${DB3_IP} ${DB3_HOST}
# END PRACTICA-WP-HA
EOF
}

echo "[1/4] Actualizando /etc/hosts e instalando HAProxy y utilidades..."
actualizar_hosts
apt-get update -y
apt-get install -y haproxy socat mariadb-client iputils-ping

echo "[2/4] Configurando /etc/haproxy/haproxy.cfg para balancear los 3 nodos Galera..."
cat > /etc/haproxy/haproxy.cfg <<EOF
global
    log /dev/log local0
    log /dev/log local1 notice
    chroot /var/lib/haproxy
    stats socket /run/haproxy/admin.sock mode 660 level admin expose-fd listeners
    stats timeout 30s
    user haproxy
    group haproxy
    daemon

defaults
    log     global
    mode    tcp
    option  tcplog
    option  dontlognull
    timeout connect 5s
    timeout client  30m
    timeout server  30m

listen mariadb_galera
    bind ${HAPROXY_IP}:${DB_PORT}
    mode tcp
    balance roundrobin
    option tcplog
    option mysql-check user ${HAPROXY_CHECK_USER} post-41
    server ${DB1_HOST} ${DB1_IP}:${DB_PORT} check inter 2s fall 2 rise 2
    server ${DB2_HOST} ${DB2_IP}:${DB_PORT} check inter 2s fall 2 rise 2
    server ${DB3_HOST} ${DB3_IP}:${DB_PORT} check inter 2s fall 2 rise 2
EOF

echo "[3/4] Configurando drop-in systemd para esperar la interfaz privada y reiniciar HAProxy..."
mkdir -p /etc/systemd/system/haproxy.service.d
cat > /etc/systemd/system/haproxy.service.d/wait-network.conf <<'EOF'
[Unit]
After=network-online.target
Wants=network-online.target

[Service]
Restart=on-failure
RestartSec=3
EOF
systemctl daemon-reload

haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable --now haproxy
systemctl restart haproxy

echo "[4/4] Verificando conectividad SQL a traves de HAProxy (${HAPROXY_IP}:${DB_PORT})..."
for i in $(seq 1 30); do
  if mariadb -h "${HAPROXY_IP}" -P "${DB_PORT}" -u "${DB_USER}" -p"${DB_PASS}" -e "SELECT @@hostname;" >/dev/null 2>&1; then
    echo "HAProxy operativo y balanceando peticiones hacia el cluster Galera."
    exit 0
  fi
  if [[ "$i" -eq 30 ]]; then
    echo "ERROR: HAProxy no pudo conectar con el cluster MariaDB Galera." >&2
    exit 1
  fi
  sleep 2
done
