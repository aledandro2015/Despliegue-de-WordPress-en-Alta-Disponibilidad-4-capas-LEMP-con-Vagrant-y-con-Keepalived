#!/bin/bash
# ==============================================================================
# Aprovisionamiento de nodos del cluster MariaDB Galera (Capa 4)
# Uso: datos.sh <bootstrap|join> <NODE_IP> <NODE_NAME>
# ==============================================================================
set -euo pipefail

ROL="${1:?ERROR: Falta especificar el rol (bootstrap o join)}"
NODE_IP="${2:?ERROR: Falta especificar la IP del nodo}"
NODE_NAME="${3:?ERROR: Falta especificar el nombre del nodo}"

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

# Comprobar si algun otro nodo Galera escucha ya en el puerto de replicacion 4567
peer_galera_activo() {
  for ip in "${DB1_IP}" "${DB2_IP}" "${DB3_IP}"; do
    [[ "${ip}" == "${NODE_IP}" ]] && continue
    if timeout 2 bash -c "cat < /dev/null > /dev/tcp/${ip}/4567" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

echo "[1/6] Actualizando /etc/hosts e instalando MariaDB Server y Galera 4..."
actualizar_hosts
apt-get update -y
apt-get install -y mariadb-server galera-4 rsync mariadb-client iputils-ping

echo "[2/6] Configurando MariaDB y parametros de replicacion Galera en ${NODE_NAME} (${NODE_IP})..."
# Comentar bind-address por defecto en 50-server.cnf para evitar colision con 60-galera.cnf
sed -i 's/^[[:space:]]*bind-address/#bind-address/' /etc/mysql/mariadb.conf.d/50-server.cnf

cat > /etc/mysql/mariadb.conf.d/60-galera.cnf <<EOF
[mysqld]
binlog_format=ROW
default-storage-engine=innodb
innodb_autoinc_lock_mode=2
bind-address=${NODE_IP}
skip-name-resolve

# Configuracion del proveedor Galera
wsrep_on=ON
wsrep_provider=/usr/lib/galera/libgalera_smm.so
wsrep_cluster_name="${GALERA_CLUSTER_NAME}"
wsrep_cluster_address="gcomm://${DB1_IP},${DB2_IP},${DB3_IP}"
wsrep_sst_method=rsync
wsrep_node_address="${NODE_IP}"
wsrep_node_name="${NODE_NAME}"
wsrep_sync_wait=1
EOF

echo "[3/6] Configurando drop-in de systemd para esperar la red privada..."
mkdir -p /etc/systemd/system/mariadb.service.d
cat > /etc/systemd/system/mariadb.service.d/wait-network.conf <<'EOF'
[Unit]
After=network-online.target
Wants=network-online.target

[Service]
Restart=on-failure
RestartSec=5
StartLimitIntervalSec=120
StartLimitBurst=10
EOF
systemctl daemon-reload
systemctl enable mariadb

echo "[4/6] Verificando estado actual del nodo e iniciando Galera (${ROL})..."
WSREP_READY="$(mariadb -Nse "SHOW STATUS LIKE 'wsrep_ready';" 2>/dev/null | awk '{print $2}' || true)"

if [[ "${WSREP_READY}" != "ON" ]]; then
  systemctl stop mariadb || true

  if [[ "${ROL}" == "bootstrap" ]]; then
    if peer_galera_activo; then
      echo "Hay otros nodos Galera activos; uniendo ${NODE_NAME} al cluster existente..."
      systemctl start mariadb
    else
      echo "Inicializando nuevo cluster Galera desde ${NODE_NAME}..."
      if [[ -f /var/lib/mysql/grastate.dat ]]; then
        sed -i 's/^safe_to_bootstrap:.*/safe_to_bootstrap: 1/' /var/lib/mysql/grastate.dat
      fi
      galera_new_cluster
    fi
  elif [[ "${ROL}" == "join" ]]; then
    echo "Esperando a que ${DB1_HOST} (${DB1_IP}:4567) este disponible..."
    for _ in $(seq 1 60); do
      if timeout 2 bash -c "cat < /dev/null > /dev/tcp/${DB1_IP}/4567" 2>/dev/null; then
        break
      fi
      sleep 2
    done
    systemctl start mariadb
  else
    echo "ERROR: Rol desconocido '${ROL}'. Use 'bootstrap' o 'join'." >&2
    exit 1
  fi
else
  echo "MariaDB Galera ya se encuentra activo y listo (wsrep_ready=ON)."
fi

echo "[5/6] Esperando a que el nodo alcance estado Primary y Synced..."
for i in $(seq 1 60); do
  ESTADO_SYNC="$(mariadb -Nse "SHOW STATUS LIKE 'wsrep_local_state_comment';" 2>/dev/null | awk '{print $2}' || true)"
  ESTADO_CLUSTER="$(mariadb -Nse "SHOW STATUS LIKE 'wsrep_cluster_status';" 2>/dev/null | awk '{print $2}' || true)"
  if [[ "${ESTADO_SYNC}" == "Synced" && "${ESTADO_CLUSTER}" == "Primary" ]]; then
    echo "Nodo ${NODE_NAME} sincronizado (Primary / Synced)."
    break
  fi
  if [[ "$i" -eq 60 ]]; then
    echo "ERROR: Tiempo de espera agotado esperando sincronizacion Galera en ${NODE_NAME}." >&2
    exit 1
  fi
  sleep 2
done

if [[ "${ROL}" == "bootstrap" ]]; then
  echo "[6/6] Creando base de datos '${DB_NAME}' y usuarios restringidos a HAProxy (${HAPROXY_IP})..."
  mariadb -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  mariadb -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'${HAPROXY_IP}' IDENTIFIED BY '${DB_PASS}';"
  mariadb -e "ALTER USER '${DB_USER}'@'${HAPROXY_IP}' IDENTIFIED BY '${DB_PASS}';"
  mariadb -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'${HAPROXY_IP}';"
  mariadb -e "CREATE USER IF NOT EXISTS '${HAPROXY_CHECK_USER}'@'${HAPROXY_IP}';"
  mariadb -e "FLUSH PRIVILEGES;"
else
  echo "[6/6] Nodo secundario ${NODE_NAME} listo."
fi
