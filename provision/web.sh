#!/bin/bash
# ==============================================================================
# Aprovisionamiento de servidores web Nginx (Capa 2 - serverweb1 / serverweb2)
# Uso: web.sh <NODE_IP>
# ==============================================================================
set -euo pipefail

NODE_IP="${1:?ERROR: Falta especificar la IP del servidor web}"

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

echo "[1/5] Actualizando /etc/hosts e instalando Nginx y cliente NFS..."
actualizar_hosts
apt-get update -y
apt-get install -y nginx nfs-common iputils-ping

echo "[2/5] Configurando montaje NFS permanente en ${WP_PATH}..."
mkdir -p "${WP_PATH}"
FSTAB_LINE="${NFS_IP}:${WP_PATH} ${WP_PATH} nfs defaults,_netdev,nofail 0 0"
if ! grep -qF "${NFS_IP}:${WP_PATH} ${WP_PATH} nfs" /etc/fstab; then
  echo "${FSTAB_LINE}" >> /etc/fstab
fi

if ! mountpoint -q "${WP_PATH}"; then
  mount "${WP_PATH}"
fi

echo "[3/5] Configurando restauracion de IP real del visitante y limite de subida en Nginx..."
cat > /etc/nginx/conf.d/realip.conf <<EOF
set_real_ip_from ${BALANCER_IP};
set_real_ip_from ${BALANCER2_IP};
set_real_ip_from ${VIP_IP};
real_ip_header X-Forwarded-For;
real_ip_recursive on;
EOF

cat > /etc/nginx/conf.d/uploads.conf <<EOF
client_max_body_size ${POST_MAX_SIZE};
EOF

echo "[4/5] Configurando VirtualHost WordPress apuntando a PHP-FPM TCP (${NFS_IP}:${PHP_FPM_PORT})..."
cat > /etc/nginx/sites-available/wordpress <<EOF
server {
    listen ${NODE_IP}:80 default_server;
    server_name _;

    root ${WP_PATH};
    index index.php index.html;

    # Cabecera de identificacion del nodo web que procesa la peticion
    add_header X-Backend-Server \$hostname always;

    access_log /var/log/nginx/access.log;
    error_log /var/log/nginx/error.log;

    location / {
        try_files \$uri \$uri/ /index.php?\$args;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass ${NFS_IP}:${PHP_FPM_PORT};
    }

    location ~ /\.ht {
        deny all;
    }
}
EOF

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/wordpress /etc/nginx/sites-enabled/wordpress

echo "[5/5] Configurando dependencia systemd de montaje NFS y arrancando Nginx..."
mkdir -p /etc/systemd/system/nginx.service.d
cat > /etc/systemd/system/nginx.service.d/wait-nfs.conf <<EOF
[Unit]
After=network-online.target remote-fs.target
Wants=network-online.target
RequiresMountsFor=${WP_PATH}

[Service]
Restart=on-failure
RestartSec=3
EOF
systemctl daemon-reload

nginx -t
systemctl enable --now nginx
systemctl restart nginx
