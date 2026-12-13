#!/bin/bash
# ==============================================================================
# Aprovisionamiento de balanceadores Nginx + Keepalived VRRP (Capa 1)
# Uso: balanceador.sh <MASTER|BACKUP> <PRIORIDAD> <NODE_IP> <PEER_IP>
# ==============================================================================
set -euo pipefail

VRRP_STATE="${1:-MASTER}"
VRRP_PRIORITY="${2:-100}"
NODE_IP="${3:-}"
PEER_IP="${4:-}"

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

NODE_IP="${NODE_IP:-${BALANCER_IP}}"
PEER_IP="${PEER_IP:-${BALANCER2_IP}}"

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

echo "[1/6] Actualizando /etc/hosts e instalando Nginx y Keepalived..."
actualizar_hosts
apt-get update -y
apt-get install -y nginx keepalived curl iputils-ping procps

echo "[2/6] Configurando formato de log con upstream y limite de subida..."
cat > /etc/nginx/conf.d/log_format.conf <<'EOF'
log_format balanceador '$remote_addr - $remote_user [$time_local] "$request" '
                       '$status $body_bytes_sent "$http_referer" '
                       '"$http_user_agent" upstream=$upstream_addr status=$upstream_status';
EOF

cat > /etc/nginx/conf.d/uploads.conf <<EOF
client_max_body_size ${POST_MAX_SIZE};
EOF

echo "[3/6] Configurando upstream y proxy inverso hacia ${WEB1_IP} y ${WEB2_IP}..."
cat > /etc/nginx/sites-available/balanceador <<EOF
upstream backend_web {
    server ${WEB1_IP}:80 max_fails=2 fail_timeout=10s;
    server ${WEB2_IP}:80 max_fails=2 fail_timeout=10s;
}

server {
    listen 80 default_server;
    server_name _;

    access_log /var/log/nginx/access.log balanceador;
    error_log /var/log/nginx/error.log;

    location / {
        proxy_pass http://backend_web;
        proxy_next_upstream error timeout invalid_header http_500 http_502 http_503 http_504;
        proxy_connect_timeout 3s;

        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$http_host;
    }
}
EOF

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/balanceador /etc/nginx/sites-enabled/balanceador

echo "[4/6] Habilitando enlace a IP flotante (ip_nonlocal_bind=1) y arrancando Nginx..."
cat > /etc/sysctl.d/99-keepalived.conf <<'EOF'
net.ipv4.ip_nonlocal_bind = 1
EOF
sysctl --system >/dev/null

nginx -t
systemctl enable --now nginx
systemctl restart nginx

echo "[5/6] Configurando Keepalived (${VRRP_STATE}, prioridad ${VRRP_PRIORITY}, VIP ${VIP_IP})..."
IF_PRIV="$(ip -o -4 addr show | awk -v ip="${NODE_IP}" '$4 ~ "^"ip"/" {print $2; exit}')"
IF_PRIV="${IF_PRIV:-eth1}"

cat > /etc/keepalived/keepalived.conf <<EOF
global_defs {
    enable_script_security
    script_user root
}

vrrp_script chk_nginx {
    script "/usr/bin/pgrep -x nginx"
    interval 2
    fall 2
    rise 2
}

vrrp_instance VI_NGINX {
    state ${VRRP_STATE}
    interface ${IF_PRIV}
    virtual_router_id ${VRRP_ROUTER_ID}
    priority ${VRRP_PRIORITY}
    advert_int 1

    unicast_src_ip ${NODE_IP}
    unicast_peer {
        ${PEER_IP}
    }

    authentication {
        auth_type PASS
        auth_pass ${VRRP_AUTH_PASS}
    }

    virtual_ipaddress {
        ${VIP_IP}/24
    }

    track_script {
        chk_nginx
    }
}
EOF

echo "[6/6] Configurando drop-in systemd y arrancando Keepalived..."
mkdir -p /etc/systemd/system/keepalived.service.d
cat > /etc/systemd/system/keepalived.service.d/wait-network.conf <<'EOF'
[Unit]
After=network-online.target nginx.service
Wants=network-online.target

[Service]
Restart=on-failure
RestartSec=3
EOF
systemctl daemon-reload

systemctl enable --now keepalived
systemctl restart keepalived
