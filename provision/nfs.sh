#!/bin/bash
# ==============================================================================
# Aprovisionamiento del servidor NFS, motor PHP-FPM y despliegue WordPress (Capa 2)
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

wp_cli() {
  runuser -u www-data -- env WP_CLI_CACHE_DIR=/tmp/wp-cli-cache \
    /usr/local/bin/wp --path="${WP_PATH}" "$@"
}

echo "[1/7] Actualizando /etc/hosts e instalando NFS Server, PHP-FPM y extensiones..."
actualizar_hosts
apt-get update -y
apt-get install -y nfs-kernel-server php-fpm php-cli php-mysql php-curl \
  php-gd php-intl php-mbstring php-xml php-zip php-bcmath php-imagick \
  mariadb-client curl unzip iputils-ping

echo "[2/7] Configurando PHP-FPM por socket TCP (${NFS_IP}:${PHP_FPM_PORT}) solo para los servidores web..."
PHP_VER="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
for sapi in fpm cli; do
  cat > "/etc/php/${PHP_VER}/${sapi}/conf.d/99-wordpress.ini" <<EOF
upload_max_filesize = ${UPLOAD_MAX_SIZE}
post_max_size = ${POST_MAX_SIZE}
memory_limit = 256M
max_execution_time = 300
cgi.fix_pathinfo = 0
EOF
done

POOL_CONF="/etc/php/${PHP_VER}/fpm/pool.d/www.conf"
sed -i -E "s|^[[:space:]]*;?[[:space:]]*listen[[:space:]]*=.*|listen = ${NFS_IP}:${PHP_FPM_PORT}|" "${POOL_CONF}"
if grep -qE '^[[:space:]]*;?[[:space:]]*listen\.allowed_clients' "${POOL_CONF}"; then
  sed -i -E "s|^[[:space:]]*;?[[:space:]]*listen\.allowed_clients[[:space:]]*=.*|listen.allowed_clients = ${WEB1_IP},${WEB2_IP}|" "${POOL_CONF}"
else
  echo "listen.allowed_clients = ${WEB1_IP},${WEB2_IP}" >> "${POOL_CONF}"
fi

mkdir -p "/etc/systemd/system/php${PHP_VER}-fpm.service.d"
cat > "/etc/systemd/system/php${PHP_VER}-fpm.service.d/wait-network.conf" <<'EOF'
[Unit]
After=network-online.target
Wants=network-online.target

[Service]
Restart=on-failure
RestartSec=3
EOF
systemctl daemon-reload
systemctl enable --now "php${PHP_VER}-fpm"
systemctl restart "php${PHP_VER}-fpm"

echo "[3/7] Instalando WP-CLI..."
if [[ ! -x /usr/local/bin/wp ]]; then
  curl -fsSL -o /usr/local/bin/wp https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
  chmod 755 /usr/local/bin/wp
fi

echo "[4/7] Esperando conectividad SQL a traves de HAProxy (${HAPROXY_IP}:${DB_PORT})..."
for i in $(seq 1 45); do
  if mariadb -h "${HAPROXY_IP}" -P "${DB_PORT}" -u "${DB_USER}" -p"${DB_PASS}" -e "SELECT 1;" >/dev/null 2>&1; then
    break
  fi
  if [[ "$i" -eq 45 ]]; then
    echo "ERROR: No se pudo conectar a MariaDB via HAProxy." >&2
    exit 1
  fi
  sleep 2
done

echo "[5/7] Descargando e instalando WordPress en ${WP_PATH} de forma idempotente..."
mkdir -p "${WP_PATH}"
chown -R www-data:www-data "${WP_PATH}"

if [[ ! -f "${WP_PATH}/wp-settings.php" ]]; then
  if ! wp_cli core download --locale="${WP_LOCALE}"; then
    wp_cli core download
  fi
fi

if [[ ! -f "${WP_PATH}/wp-config.php" ]]; then
  wp_cli config create \
    --dbname="${DB_NAME}" \
    --dbuser="${DB_USER}" \
    --dbpass="${DB_PASS}" \
    --dbhost="${HAPROXY_IP}:${DB_PORT}" \
    --locale="${WP_LOCALE}" \
    --extra-php <<'PHP'
if (isset($_SERVER['HTTP_X_FORWARDED_PROTO']) && $_SERVER['HTTP_X_FORWARDED_PROTO'] === 'https') {
    $_SERVER['HTTPS'] = 'on';
}
if (isset($_SERVER['HTTP_X_FORWARDED_HOST'])) {
    $_SERVER['HTTP_HOST'] = $_SERVER['HTTP_X_FORWARDED_HOST'];
}
PHP
fi

if ! wp_cli core is-installed >/dev/null 2>&1; then
  wp_cli core install \
    --url="${WP_URL}" \
    --title="${WP_TITLE}" \
    --admin_user="${WP_ADMIN_USER}" \
    --admin_password="${WP_ADMIN_PASS}" \
    --admin_email="${WP_ADMIN_EMAIL}" \
    --locale="${WP_LOCALE}" \
    --skip-email
fi

echo "[6/7] Configurando idioma, zona horaria, tema, entrada inicial y permisos..."
wp_cli language core install "${WP_LOCALE}" --activate >/dev/null 2>&1 || true
wp_cli option update blogname "${WP_TITLE}"
wp_cli option update timezone_string "${WP_TIMEZONE}"
wp_cli rewrite structure '/%postname%/' --hard

if wp_cli theme is-installed "${WP_THEME}" >/dev/null 2>&1; then
  wp_cli theme activate "${WP_THEME}"
else
  wp_cli theme install "${WP_THEME}" --activate
fi

for tema in $(wp_cli theme list --status=inactive --field=name); do
  wp_cli theme delete "${tema}"
done
wp_cli language theme install --all "${WP_LOCALE}" >/dev/null 2>&1 || true

# Eliminar entrada de ejemplo inicial si existe
ID_HELLO="$(wp_cli post list --post_type=post --post_status=any --name=hello-world --format=ids || true)"
[[ -n "${ID_HELLO}" ]] && wp_cli post delete "${ID_HELLO}" --force

# Crear entrada propia de forma idempotente
ID_PROPIO="$(wp_cli post list --post_type=post --post_status=any --name=arquitectura-ha-4-capas --format=ids || true)"
if [[ -z "${ID_PROPIO}" ]]; then
  wp_cli post create --user="${WP_ADMIN_USER}" --post_type=post --post_status=publish \
    --post_name="arquitectura-ha-4-capas" \
    --post_title="Despliegue WordPress en Alta Disponibilidad de 4 Capas" \
    --post_content="<!-- wp:paragraph --><p>Portal WordPress desplegado por Alejandro Duque sobre Nginx, PHP-FPM remoto, NFS, HAProxy y MariaDB Galera.</p><!-- /wp:paragraph -->"
fi

mkdir -p "${WP_PATH}/wp-content/uploads"
chown -R www-data:www-data "${WP_PATH}"
find "${WP_PATH}" -type d -exec chmod 755 {} +
find "${WP_PATH}" -type f -exec chmod 644 {} +
chmod 640 "${WP_PATH}/wp-config.php"

echo "[7/7] Exportando ${WP_PATH} por NFS unicamente a los dos servidores web (con root_squash)..."
sed -i '\|^[[:space:]]*'"${WP_PATH}"'[[:space:]]|d' /etc/exports
echo "${WP_PATH} ${WEB1_IP}(rw,sync,no_subtree_check,root_squash) ${WEB2_IP}(rw,sync,no_subtree_check,root_squash)" >> /etc/exports

exportfs -ra
systemctl enable --now nfs-kernel-server
systemctl restart nfs-kernel-server
