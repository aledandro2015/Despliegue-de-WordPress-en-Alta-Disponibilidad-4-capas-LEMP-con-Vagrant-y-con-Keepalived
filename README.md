# Despliegue de WordPress en Alta Disponibilidad (4 capas LEMP) con Vagrant

![Debian 12](https://img.shields.io/badge/Debian_12-A81D33?style=for-the-badge&logo=debian&logoColor=white)
![Vagrant](https://img.shields.io/badge/Vagrant-1868F2?style=for-the-badge&logo=vagrant&logoColor=white)
![VMware](https://img.shields.io/badge/VMware_Workstation-607078?style=for-the-badge&logo=vmware&logoColor=white)
![Nginx](https://img.shields.io/badge/Nginx-Load_Balancer_%26_Web-009639?style=for-the-badge&logo=nginx&logoColor=white)
![Keepalived](https://img.shields.io/badge/Keepalived-VRRP_VIP-2E7D32?style=for-the-badge&logo=linux&logoColor=white)
![PHP 8.2](https://img.shields.io/badge/PHP_8.2-FPM_TCP-777BB4?style=for-the-badge&logo=php&logoColor=white)
![NFS](https://img.shields.io/badge/NFS-v4_Shared_Storage-4A5568?style=for-the-badge&logo=linux&logoColor=white)
![HAProxy](https://img.shields.io/badge/HAProxy-MySQL_Balancer-10609B?style=for-the-badge&logo=haproxy&logoColor=white)
![MariaDB Galera](https://img.shields.io/badge/MariaDB-Galera_Cluster_3x-003545?style=for-the-badge&logo=mariadb&logoColor=white)
![WordPress](https://img.shields.io/badge/WordPress-WP--CLI-21759B?style=for-the-badge&logo=wordpress&logoColor=white)

**Autor:** Alejandro Duque  
**Módulo:** Implantación de Aplicaciones Web (IAW) — 2º ASIR  
**Curso:** 2026/2027  
**Entorno de despliegue:** Vagrant + VMware Workstation (`vmware_desktop`) sobre CachyOS Linux  

En esta práctica de **Implantación de Aplicaciones Web (IAW)** despliego **WordPress** sobre una infraestructura en **alta disponibilidad de 4 capas** basada en una pila **LEMP**, todo automatizado con **Vagrant**, **VMware Workstation** y scripts en **Bash**. La infraestructura base parte de 8 máquinas y se amplía con un segundo balanceador Nginx y **Keepalived (VRRP)** hasta **9 máquinas virtuales Debian 12 (`generic/debian12`)** conectadas en una red privada interna (`192.168.56.0/24`), compartiendo la IP flotante `192.168.56.100` en Capa 1 y exponiendo únicamente `balanceadorAlejandro` hacia el equipo anfitrión mediante el puerto mapeado (`8080 -> 80`).

---

## Índice de contenidos

1. [Introducción teórica y arquitectura de 4 capas](#1-introducción-teórica-y-arquitectura-de-4-capas)
2. [Arquitectura, diagrama de red y direccionamiento IP](#2-arquitectura-diagrama-de-red-y-direccionamiento-ip)
3. [Requisitos previos y estructura del repositorio](#3-requisitos-previos-y-estructura-del-repositorio)
4. [Diseño de la infraestructura (`Vagrantfile` y `.env.example`)](#4-diseño-de-la-infraestructura-vagrantfile-y-envexample)
5. [Capa 4: Clúster MariaDB Galera (`provision/datos.sh`)](#5-capa-4-clúster-mariadb-galera-provisiondatossh)
6. [Capa 3: Balanceador de base de datos HAProxy (`provision/haproxy.sh`)](#6-capa-3-balanceador-de-base-de-datos-haproxy-provisionhaproxysh)
7. [Capa 2: Servidor NFS, motor PHP-FPM y WordPress (`provision/nfs.sh`)](#7-capa-2-servidor-nfs-motor-php-fpm-y-wordpress-provisionnfssh)
8. [Capa 2: Servidores web Nginx (`provision/web.sh`)](#8-capa-2-servidores-web-nginx-provisionwebsh)
9. [Capa 1: Balanceadores de carga Nginx y Keepalived (`provision/balanceador.sh`)](#9-capa-1-balanceadores-de-carga-nginx-y-keepalived-provisionbalanceadorsh)
10. [Comprobación y validación de la infraestructura](#10-comprobación-y-validación-de-la-infraestructura)
11. [Cómo volver a arrancar el clúster Galera después de apagar todas las máquinas](#11-cómo-volver-a-arrancar-el-clúster-galera-después-de-apagar-todas-las-máquinas)
12. [Alta disponibilidad en Capa 1: segundo balanceador y Keepalived (VRRP)](#12-alta-disponibilidad-en-capa-1-segundo-balanceador-y-keepalived-vrrp)
13. [Screencast demostrativo](#13-screencast-demostrativo)
14. [Incidencias encontradas y soluciones aplicadas](#14-incidencias-encontradas-y-soluciones-aplicadas)
15. [Decisiones técnicas, bibliografía y uso de Inteligencia Artificial](#15-decisiones-técnicas-bibliografía-y-uso-de-inteligencia-artificial)

---

## 1. Introducción teórica y arquitectura de 4 capas

En lugar de meter toda la pila en un solo servidor, esta arquitectura reparte cada función en **4 capas** para que no haya puntos únicos de fallo en el servicio web ni en la base de datos. Si cae uno de los servidores web o un nodo de datos, la aplicación sigue respondiendo con normalidad:

* **Capa 1 — Balanceador de carga frontal (`balanceadorAlejandro`):** Es la única máquina accesible desde el anfitrión mediante el puerto mapeado (`8080 -> 80`). Usa **Nginx** como proxy inverso para repartir las visitas entre los dos servidores web, dejar de mandar tráfico si uno cae y apuntar en sus *logs* qué servidor respondió cada petición.
* **Capa 2 — Servidores web (`serverweb1Alejandro` y `serverweb2Alejandro`) + Servidor NFS y PHP-FPM (`serverNFSAlejandro`):**
  * Los dos servidores **Nginx** montan por **NFS** la carpeta de WordPress (`/var/www/wordpress`), guardan en sus registros la IP real del visitante (no la del balanceador) mediante `X-Forwarded-For`, añaden la cabecera `X-Backend-Server` con su nombre de equipo y envían el código `.php` por red al motor **PHP 8.2-FPM** usando un socket TCP (`192.168.56.20:9000`).
  * **`serverNFSAlejandro`** es el único que almacena los archivos de WordPress y las subidas multimedia (`wp-content/uploads`). Comparte esa carpeta por NFS solo con los dos servidores web usando `root_squash`, y ejecuta **PHP-FPM** aceptando únicamente peticiones de `192.168.56.21` y `192.168.56.22`.
* **Capa 3 — Balanceador de base de datos (`proxyBBDDAlejandro`):** Ejecuta **HAProxy** en modo TCP (`192.168.56.30:3306`) para repartir las consultas de WordPress entre los tres nodos del clúster y comprobar si están vivos (`mysql-check`), dejando de enviarles conexiones cuando alguno se apaga.
* **Capa 4 — Clúster de datos síncrono (`serverdatosAlejandro`, `serverdatos2Alejandro` y `serverdatos3Alejandro`):** Son tres nodos **MariaDB** con **Galera 4** sincronizados entre sí: cualquier cambio que se escribe en uno se copia al instante en los otros dos. Además, el usuario `wp_usuario` solo tiene permiso para conectarse desde HAProxy (`192.168.56.30`).

---

## 2. Arquitectura, diagrama de red y direccionamiento IP

```text
+-----------------------------------------------------------------------------------+
|                        EQUIPO ANFITRIÓN (CachyOS Linux)                           |
|                             http://localhost:8080                                 |
+-----------------------------------------+-----------------------------------------+
                                          | Port Forwarding (8080 -> 80)
                                          v
+-----------------------------------------------------------------------------------+
| CAPA 1 (Keepalived / VRRP): IP Flotante (VIP) 192.168.56.100                      |
|   - balanceadorAlejandro (MASTER, prio 100):  192.168.56.10  [8080 -> 80]         |
|   - balanceador2Alejandro (BACKUP, prio 90):  192.168.56.11  [Solo red interna]   |
+-----------------------------------------+-----------------------------------------+
                                          | HTTP (80) - Red interna 192.168.56.0/24
                      +-------------------+-------------------+
                      v                                       v
+-------------------------------------+   +-----------------------------------------+
| CAPA 2: serverweb1Alejandro         |   | CAPA 2: serverweb2Alejandro             |
|   - IP Privada: 192.168.56.21       |   |   - IP Privada: 192.168.56.22           |
|   - Nginx + realip + X-Backend      |   |   - Nginx + realip + X-Backend          |
+--------------------+----------------+   +-------------------+---------------------+
                     |                                        |
                     +--------------------+-------------------+
                                          | NFSv4 (2049) + FastCGI TCP (9000)
                                          v
+-----------------------------------------------------------------------------------+
| CAPA 2 (Almacenamiento y lógica): serverNFSAlejandro                              |
|   - IP Privada: 192.168.56.20  |  NFS (/var/www/wordpress) + PHP 8.2-FPM (9000)   |
|   - WordPress instalado con WP-CLI apuntando a HAProxy (192.168.56.30:3306)       |
+-----------------------------------------+-----------------------------------------+
                                          | SQL TCP (3306)
                                          v
+-----------------------------------------------------------------------------------+
| CAPA 3 (Balanceador BD): proxyBBDDAlejandro                                       |
|   - IP Privada: 192.168.56.30  |  HAProxy TCP roundrobin + mysql-check            |
+-----------------------------------------+-----------------------------------------+
                                          | SQL TCP (3306)
             +----------------------------+----------------------------+
             v                            v                            v
 +-----------------------+    +-----------------------+    +-----------------------+
 | CAPA 4 (Galera 1)     |    | CAPA 4 (Galera 2)     |    | CAPA 4 (Galera 3)     |
 | serverdatosAlejandro  |<-->| serverdatos2Alejandro |<-->| serverdatos3Alejandro |
 | 192.168.56.41:3306    |    | 192.168.56.42:3306    |    | 192.168.56.43:3306    |
 | 1024 MB / 2 vCPU      |    | 1024 MB / 2 vCPU      |    | 1024 MB / 2 vCPU      |
 +-----------------------+    +-----------------------+    +-----------------------+
                 Replicación síncrona Galera (puertos 4567, 4568, 4444)
```

### Direccionamiento IP, orden de arranque y recursos asignados

Como mi equipo tiene **62 GiB de RAM**, he dejado la memoria que indica el enunciado: `1024 MB` para cada nodo del clúster Galera y `512 MB` para el resto (unos `5,5 GB` en total). En el `Vagrantfile` las máquinas están ordenadas para que, al lanzar `vagrant up`, cada una encuentre ya listos los servicios que necesita:

| Orden | Máquina (`hostname`) | Capa | Caja base / SO | IP privada (`192.168.56.0/24`) | RAM / vCPU | Puerto expuesto al anfitrión | Servicios principales |
| :---: | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `serverdatosAlejandro` | Capa 4 | `generic/debian12` | `192.168.56.41` | 1024 MB / 2 | Ninguno | MariaDB Server + Galera 4 (*bootstrap*) |
| 2 | `serverdatos2Alejandro` | Capa 4 | `generic/debian12` | `192.168.56.42` | 1024 MB / 2 | Ninguno | MariaDB Server + Galera 4 (*join*) |
| 3 | `serverdatos3Alejandro` | Capa 4 | `generic/debian12` | `192.168.56.43` | 1024 MB / 2 | Ninguno | MariaDB Server + Galera 4 (*join*) |
| 4 | `proxyBBDDAlejandro` | Capa 3 | `generic/debian12` | `192.168.56.30` | 512 MB / 1 | Ninguno | HAProxy (`3306/tcp`) |
| 5 | `serverNFSAlejandro` | Capa 2 | `generic/debian12` | `192.168.56.20` | 512 MB / 1 | Ninguno | NFS Server + PHP 8.2-FPM (`9000/tcp`) + WP-CLI |
| 6 | `serverweb1Alejandro` | Capa 2 | `generic/debian12` | `192.168.56.21` | 512 MB / 1 | Ninguno | Nginx + cliente NFS |
| 7 | `serverweb2Alejandro` | Capa 2 | `generic/debian12` | `192.168.56.22` | 512 MB / 1 | Ninguno | Nginx + cliente NFS |
| 8 | `balanceadorAlejandro` | Capa 1 | `generic/debian12` | `192.168.56.10` | 512 MB / 1 | `8080 -> 80` | Nginx balanceador + Keepalived (`MASTER`) |
| 9 | `balanceador2Alejandro` | Capa 1 | `generic/debian12` | `192.168.56.11` | 512 MB / 1 | Ninguno | Nginx balanceador + Keepalived (`BACKUP`) |

Además, ambos balanceadores comparten la **IP flotante (VIP) `192.168.56.100`** en la red privada `192.168.56.0/24` mediante el protocolo VRRP de Keepalived.

---

## 3. Requisitos previos y estructura del repositorio

### Requisitos en el sistema anfitrión

Para reproducir el despliegue en **CachyOS Linux** con terminal **`fish`**:

1. **VMware Workstation** instalado con la red privada `192.168.56.0/24` disponible (`vmware-networks`).
2. **[Vagrant](https://developer.hashicorp.com/vagrant/install)** junto al plugin **`vagrant-vmware-desktop`** y el servicio **`vagrant-vmware-utility`** activo:
   ```fish
   vagrant plugin install vagrant-vmware-desktop
   sudo systemctl enable --now vagrant-vmware-utility
   ```
3. Al menos **6 GB de memoria RAM libres** y el puerto **`8080/tcp`** disponible en el equipo anfitrión.
4. Conexión a Internet durante el primer aprovisionamiento para descargar la caja base `generic/debian12`, los paquetes APT, WP-CLI, WordPress y el tema Astra.

### Estructura del repositorio

```text
practica-wordpress-ha/
├── Vagrantfile                              # Definición de las 8 VMs en orden, red privada y provisioners
├── .env.example                             # Plantilla pública de variables (red, Galera, PHP y WordPress)
├── README.md                                # Memoria técnica completa de la práctica
├── provision/
│   ├── datos.sh                             # Despliegue idempotente de MariaDB + Galera 4 (bootstrap / join)
│   ├── haproxy.sh                           # Configuración TCP de HAProxy con mysql-check
│   ├── nfs.sh                               # Instalación de PHP-FPM TCP, WordPress (WP-CLI) y export NFS
│   ├── web.sh                               # Montaje NFS, realip y VirtualHost Nginx hacia PHP-FPM TCP
│   └── balanceador.sh                       # Upstream backend_web con tolerancia a fallos y log de upstream
├── capturas/
│   ├── 01_status_puertos.png                # Estado de las 8 VMs y puertos mapeados
│   ├── 02_ping_red_interna.png              # Conectividad ICMP entre las 8 máquinas
│   ├── 03_nfs_phpfpm.png                    # Exportaciones NFS, socket TCP 9000 y df -h en ambos servidores web
│   ├── 04_galera_estado.png                 # Estado Primary/Synced y tamaño 3 en los 3 nodos Galera
│   ├── 05_haproxy_reparto_rechazo.png       # Reparto SQL vía HAProxy y rechazo directo a nodo
│   ├── 06_wordpress_portada.png             # Portada de WordPress desde el navegador del anfitrión
│   ├── 07_balanceo_cabeceras_logs.png       # Alternancia X-Backend-Server, log balanceador e IP real en web
│   ├── 08_imagen_nfs_ambos_web.png          # Subida de imagen verificada en ambos servidores web
│   ├── 09_failover_web.png                  # Parada y recuperación de serverweb1Alejandro
│   ├── 10_replicacion_3_nodos.png           # Nueva entrada replicada en los 3 nodos Galera
│   ├── 11_failover_galera.png               # Caída de nodo 3, escritura y resincronización posterior
│   ├── 12_keepalived_master.png             # IP flotante 192.168.56.100 activa en el MASTER
│   ├── 13_vip_peticiones_nfs.png            # Peticiones HTTP desde serverNFSAlejandro a la VIP
│   ├── 14_keepalived_failover.png           # Salto de la VIP a balanceador2Alejandro al caer el MASTER
│   ├── 15_keepalived_recuperacion.png       # Recuperación de la VIP en balanceadorAlejandro al arrancar
│   ├── error01_reinicio_red_vmware.png      # Corte de conexión SSH en vagrant up al reconfigurar adaptadores
│   └── error02_eth1_sin_ip.png              # Interfaz eth1 caída y fallo de montaje NFS tras corte SSH
└── screencast/
    ├── wordpress-ha.mp4                     # Vídeo demostrativo de los 12 puntos de la Práctica 2
    └── keepalived.mp4                       # Vídeo demostrativo de Keepalived e IP flotante (6 puntos)
```


---

## 4. Diseño de la infraestructura (`Vagrantfile` y `.env.example`)

### 4.1. Archivo `Vagrantfile`

```ruby
Vagrant.configure("2") do |config|
  # Caja base Debian 12 compatible con VMware Desktop
  config.vm.box = "generic/debian12"

  # Sincronizacion explicita por rsync para garantizar acceso a /vagrant en VMware
  config.vm.synced_folder ".", "/vagrant", type: "rsync",
    rsync__exclude: [".vagrant/", "capturas/", "screencast/"]

  # ============================================================================
  # CAPA 4: Cluster MariaDB Galera (3 nodos) - Se levantan primero
  # ============================================================================
  config.vm.define "serverdatosAlejandro" do |db1|
    db1.vm.hostname = "serverdatosAlejandro"
    db1.vm.network "private_network", ip: "192.168.56.41"

    db1.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "1024"
      v.cpus = 2
      v.linked_clone = false
    end

    db1.vm.provision "shell", path: "provision/datos.sh",
      args: ["bootstrap", "192.168.56.41", "serverdatosAlejandro"]
  end

  config.vm.define "serverdatos2Alejandro" do |db2|
    db2.vm.hostname = "serverdatos2Alejandro"
    db2.vm.network "private_network", ip: "192.168.56.42"

    db2.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "1024"
      v.cpus = 2
      v.linked_clone = false
    end

    db2.vm.provision "shell", path: "provision/datos.sh",
      args: ["join", "192.168.56.42", "serverdatos2Alejandro"]
  end

  config.vm.define "serverdatos3Alejandro" do |db3|
    db3.vm.hostname = "serverdatos3Alejandro"
    db3.vm.network "private_network", ip: "192.168.56.43"

    db3.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "1024"
      v.cpus = 2
      v.linked_clone = false
    end

    db3.vm.provision "shell", path: "provision/datos.sh",
      args: ["join", "192.168.56.43", "serverdatos3Alejandro"]
  end

  # ============================================================================
  # CAPA 3: Balanceador de Base de Datos HAProxy
  # ============================================================================
  config.vm.define "proxyBBDDAlejandro" do |haproxy|
    haproxy.vm.hostname = "proxyBBDDAlejandro"
    haproxy.vm.network "private_network", ip: "192.168.56.30"

    haproxy.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    haproxy.vm.provision "shell", path: "provision/haproxy.sh"
  end

  # ============================================================================
  # CAPA 2 (Almacenamiento y logica PHP): Servidor NFS + PHP-FPM + WordPress
  # ============================================================================
  config.vm.define "serverNFSAlejandro" do |nfs|
    nfs.vm.hostname = "serverNFSAlejandro"
    nfs.vm.network "private_network", ip: "192.168.56.20"

    nfs.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    nfs.vm.provision "shell", path: "provision/nfs.sh"
  end

  # ============================================================================
  # CAPA 2 (Frontend interno): Dos servidores web Nginx
  # ============================================================================
  config.vm.define "serverweb1Alejandro" do |web1|
    web1.vm.hostname = "serverweb1Alejandro"
    web1.vm.network "private_network", ip: "192.168.56.21"

    web1.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    web1.vm.provision "shell", path: "provision/web.sh",
      args: ["192.168.56.21"]
  end

  config.vm.define "serverweb2Alejandro" do |web2|
    web2.vm.hostname = "serverweb2Alejandro"
    web2.vm.network "private_network", ip: "192.168.56.22"

    web2.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    web2.vm.provision "shell", path: "provision/web.sh",
      args: ["192.168.56.22"]
  end

  # ============================================================================
  # CAPA 1: Balanceadores de carga Nginx + Keepalived (solo el 1 expuesto)
  # ============================================================================
  config.vm.define "balanceadorAlejandro" do |bal|
    bal.vm.hostname = "balanceadorAlejandro"
    bal.vm.network "private_network", ip: "192.168.56.10"
    bal.vm.network "forwarded_port", guest: 80, host: 8080

    bal.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    bal.vm.provision "shell", path: "provision/balanceador.sh",
      args: ["MASTER", "100", "192.168.56.10", "192.168.56.11"]
  end

  config.vm.define "balanceador2Alejandro" do |bal2|
    bal2.vm.hostname = "balanceador2Alejandro"
    bal2.vm.network "private_network", ip: "192.168.56.11"

    bal2.vm.provider "vmware_desktop" do |v|
      v.gui = false
      v.memory = "512"
      v.cpus = 1
      v.linked_clone = false
    end

    bal2.vm.provision "shell", path: "provision/balanceador.sh",
      args: ["BACKUP", "90", "192.168.56.11", "192.168.56.10"]
  end
end
```

### 4.2. Explicación detallada del `Vagrantfile`

* `config.vm.box = "generic/debian12"`: Usa la imagen de Debian 12 (*Bookworm*) compatible con VMware Workstation.
* `config.vm.synced_folder ".", "/vagrant", type: "rsync", ...`: Sincroniza la carpeta del proyecto dentro de `/vagrant` en todas las VMs (sin depender de HGFS), excluyendo `.vagrant/`, `capturas/` y `screencast/`.
* **Orden de creación (`config.vm.define`):** Vagrant levanta y aprovisiona en orden de arriba abajo. Así arranca primero el clúster Galera (`serverdatosAlejandro` como `bootstrap` y los otros dos como `join`), luego `proxyBBDDAlejandro`, después `serverNFSAlejandro` (que ya puede conectar con HAProxy para instalar WordPress), a continuación los dos servidores web (que montan la carpeta recién exportada por NFS) y por último los dos balanceadores (`balanceadorAlejandro` como `MASTER` y `balanceador2Alejandro` como `BACKUP`).
* `private_network` (`192.168.56.10` a `.43`): Conecta las 9 máquinas dentro de la red privada interna `192.168.56.0/24`.
* `forwarded_port` (`guest: 80, host: 8080`): Solo se pone en `balanceadorAlejandro`, para que el anfitrión no pueda entrar directamente a las capas 2, 3 ni 4 ni al segundo balanceador.
* `v.gui = false` y `v.linked_clone = false`: Arranca las máquinas en segundo plano sin ventana gráfica y evita errores con clones enlazados al reiniciarlas.

### 4.3. Plantilla de variables de entorno (`.env.example`)

```bash
# ==============================================================================
# Variables de entorno - WordPress en Alta Disponibilidad (4 capas LEMP)
# Plantilla publica para GitHub (.env.example). Copiar a .env antes de usar.
# ==============================================================================

# Capa 1: Balanceadores Nginx + Keepalived (VRRP)
BALANCER_HOST="balanceadorAlejandro"
BALANCER_IP="192.168.56.10"
BALANCER2_HOST="balanceador2Alejandro"
BALANCER2_IP="192.168.56.11"
VIP_IP="192.168.56.100"
VRRP_ROUTER_ID="51"
VRRP_AUTH_PASS="ha_pass"
HOST_HTTP_PORT="8080"

# Capa 2: Servidor NFS + PHP-FPM y Servidores Web Nginx
NFS_HOST="serverNFSAlejandro"
NFS_IP="192.168.56.20"
PHP_FPM_PORT="9000"

WEB1_HOST="serverweb1Alejandro"
WEB1_IP="192.168.56.21"
WEB2_HOST="serverweb2Alejandro"
WEB2_IP="192.168.56.22"

# Capa 3: Balanceador de Base de Datos HAProxy
HAPROXY_HOST="proxyBBDDAlejandro"
HAPROXY_IP="192.168.56.30"
DB_PORT="3306"

# Capa 4: Cluster MariaDB Galera (3 nodos)
DB1_HOST="serverdatosAlejandro"
DB1_IP="192.168.56.41"
DB2_HOST="serverdatos2Alejandro"
DB2_IP="192.168.56.42"
DB3_HOST="serverdatos3Alejandro"
DB3_IP="192.168.56.43"
GALERA_CLUSTER_NAME="galera_alejandro"

# Base de datos WordPress y usuario de health-check para HAProxy
DB_NAME="wordpress"
DB_USER="wp_usuario"
DB_PASS="Ejemplo_Pass_BD_2026!"
HAPROXY_CHECK_USER="haproxy_check"

# Configuracion de WordPress y PHP
WP_PATH="/var/www/wordpress"
WP_URL="http://localhost:8080"
WP_LOCALE="es_ES"
WP_TIMEZONE="Europe/Madrid"
WP_TITLE="Portal WordPress HA de Alejandro Duque"
WP_THEME="astra"
WP_ADMIN_USER="alejandro"
WP_ADMIN_PASS="Ejemplo_Admin_2026!"
WP_ADMIN_EMAIL="alejandro@ejemplo.local"

# Limites de subida en PHP y Nginx
UPLOAD_MAX_SIZE="64M"
POST_MAX_SIZE="65M"
```

Todos los scripts de `provision/` cargan `/vagrant/.env` (o `/vagrant/.env.example` si se clona el repositorio y se ejecuta `vagrant up` sin copiarlo antes), limpiando posibles saltos de línea de Windows con `sed 's/\r$//'`.

---

## 5. Capa 4: Clúster MariaDB Galera (`provision/datos.sh`)

### 5.1. Contenido de `provision/datos.sh`

```bash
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
```

### 5.2. Explicación detallada de las órdenes

* `actualizar_hosts()`: Borra el bloque anterior `# BEGIN PRACTICA-WP-HA` (si existe) y vuelve a escribir las 8 máquinas en `/etc/hosts` para poder hacer `ping` por nombre sin duplicar líneas si se vuelve a ejecutar el script.
* `apt-get install -y mariadb-server galera-4 rsync ...`: Instala MariaDB, Galera 4 y `rsync` para la sincronización inicial de datos entre nodos (*SST*).
* `/etc/mysql/mariadb.conf.d/60-galera.cnf`:
  * `binlog_format=ROW`, `default-storage-engine=innodb` e `innodb_autoinc_lock_mode=2`: opciones obligatorias para que Galera replique correctamente.
  * `bind-address=${NODE_IP}` y `skip-name-resolve`: hacen que MariaDB escuche solo en la IP de la red interna y no pierda tiempo resolviendo nombres inversos.
  * `wsrep_cluster_address="gcomm://192.168.56.41,192.168.56.42,192.168.56.43"`: IPs de los tres nodos que forman el clúster.
  * `wsrep_sync_wait=1`: hace que cada `SELECT` espere a tener los últimos cambios antes de responder, así no se ven datos antiguos al ir cambiando de nodo desde HAProxy.
* `wait-network.conf`: Archivo de `systemd` para que MariaDB espere a que la red privada esté levantada antes de arrancar tras un reinicio.
* Arranque idempotente (`bootstrap` / `join`): Si el nodo ya está listo (`wsrep_ready = ON`), no lo toca. Si es `bootstrap` y no hay ningún otro nodo escuchando en el puerto `4567`, inicia el clúster con `galera_new_cluster` (y si ya hay nodos activos, se une con `systemctl start mariadb`). Los nodos `join` esperan a que `serverdatosAlejandro` abra el puerto `4567` antes de arrancar.
* Usuarios SQL restringidos a HAProxy: Crea la base de datos `wordpress`, el usuario `'wp_usuario'@'192.168.56.30'` con permisos solo sobre `wordpress.*` (para que dé error si alguien intenta conectar directo al nodo) y `'haproxy_check'@'192.168.56.30'` sin contraseña para las comprobaciones de estado de HAProxy.

---

## 6. Capa 3: Balanceador de base de datos HAProxy (`provision/haproxy.sh`)

### 6.1. Contenido de `provision/haproxy.sh`

```bash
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
```

### 6.2. Explicación detallada de las órdenes

* Bloque `listen mariadb_galera`: Escucha en `192.168.56.30:3306` en modo TCP y reparte las conexiones por turnos (`balance roundrobin`) entre los tres nodos.
* `option mysql-check user haproxy_check post-41`: Comprueba que MariaDB responde de verdad usando el protocolo MySQL/MariaDB (no solo que el puerto TCP esté abierto).
* `check inter 2s fall 2 rise 2`: Revisa cada nodo cada 2 segundos; si falla dos veces seguidas deja de enviarle conexiones hasta que vuelva a responder bien dos veces.
* `haproxy -c -f /etc/haproxy/haproxy.cfg`: Comprueba que la configuración no tiene errores antes de reiniciar el servicio.

---

## 7. Capa 2: Servidor NFS, motor PHP-FPM y WordPress (`provision/nfs.sh`)

### 7.1. Contenido de `provision/nfs.sh`

```bash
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
```

### 7.2. Explicación detallada de las órdenes

* **PHP-FPM por socket TCP:** En `/etc/php/8.2/fpm/pool.d/www.conf` cambia el socket local por `listen = 192.168.56.20:9000` y restringe qué máquinas pueden enviarle peticiones con `listen.allowed_clients = 192.168.56.21,192.168.56.22`. También sube el límite de archivos a `64M` / `65M` y pone `cgi.fix_pathinfo = 0`.
* **WordPress detrás de balanceador (`wp-config.php`):** Con `wp config create --dbhost="192.168.56.30:3306"` conecta WordPress a través de HAProxy y añade en `wp-config.php` el bloque para leer `HTTP_X_FORWARDED_PROTO` y `HTTP_X_FORWARDED_HOST` cuando llega tráfico desde el balanceador.
* **Despliegue idempotente con WP-CLI:** Antes de descargar o instalar comprueba si ya existen `wp-settings.php`, `wp-config.php`, `wp core is-installed` y la entrada `arquitectura-ha-4-capas` para poder volver a ejecutar el script sin fallos ni duplicados. Instala y activa el tema `astra`, borra los temas sin usar y deja los permisos correctos (`www-data:www-data`, `755` en carpetas, `644` en archivos y `640` en `wp-config.php`).
* **Exportación NFS segura:** Añade `/var/www/wordpress` a `/etc/exports` permitiendo el acceso solo a `192.168.56.21` y `192.168.56.22` con `root_squash`, para que el `root` de los servidores web no tenga permisos de `root` en la carpeta compartida.

---

## 8. Capa 2: Servidores web Nginx (`provision/web.sh`)

Ambos nodos frontales internos (`serverweb1Alejandro` y `serverweb2Alejandro`) comparten exactamente el mismo script parametrizado por su dirección IP.

### 8.1. Contenido de `provision/web.sh`

```bash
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
```

### 8.2. Explicación detallada de las órdenes

* **Montaje NFS al arrancar (`/etc/fstab`):** Añade `192.168.56.20:/var/www/wordpress /var/www/wordpress nfs defaults,_netdev,nofail 0 0` solo si no estaba ya en el fichero. La opción `_netdev` hace que espere a tener red antes de montar.
* **IP real del visitante (`realip.conf`):** Con `set_real_ip_from` apuntando a los dos balanceadores (`192.168.56.10` y `192.168.56.11`) y a la IP flotante (`192.168.56.100`) junto a `real_ip_header X-Forwarded-For;`, Nginx guarda en `/var/log/nginx/access.log` la IP real de quien entra a la web y no la de los balanceadores.
* **Cabecera identificativa y PHP remoto:** `add_header X-Backend-Server $hostname always;` añade el nombre del servidor en cada respuesta, y `fastcgi_pass 192.168.56.20:9000;` manda los `.php` por red a `serverNFSAlejandro`.
* `wait-nfs.conf`: Con `RequiresMountsFor=/var/www/wordpress` evita que Nginx arranque antes de haberse montado la carpeta por NFS.

---

## 9. Capa 1: Balanceadores de carga Nginx y Keepalived (`provision/balanceador.sh`)

Ambos balanceadores (`balanceadorAlejandro` como `MASTER` y `balanceador2Alejandro` como `BACKUP`) comparten exactamente el mismo script parametrizado con su rol VRRP, prioridad, IP propia e IP del compañero.

### 9.1. Contenido de `provision/balanceador.sh`

```bash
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
```

### 9.2. Explicación detallada de las órdenes

* `log_format balanceador`: Añade `upstream=$upstream_addr status=$upstream_status` al final de cada línea de `/var/log/nginx/access.log` para ver exactamente a qué servidor web (`192.168.56.21:80` o `192.168.56.22:80`) se envió cada visita.
* `upstream backend_web`: Reparte entre los dos servidores web y, gracias a `max_fails=2 fail_timeout=10s`, `proxy_next_upstream` y `proxy_connect_timeout 3s;`, si uno se apaga o no contesta, pasa la petición al otro sin que el usuario vea ningún fallo.
* Cabeceras `proxy_set_header`: Mantiene el puerto `:8080` en `Host $http_host` y reenvía la IP del cliente (`X-Real-IP` y `X-Forwarded-For`) junto al protocolo.
* `ip_nonlocal_bind = 1` y Keepalived: Permite que el sistema trabaje sin errores aunque la IP flotante `192.168.56.100` esté activa solo en uno de los dos balanceadores, y configura la instancia VRRP en modo *unicast* vigilando el proceso `nginx` (detallado en el apartado 12).

---

## 10. Comprobación y validación de la infraestructura

### 10.1. Despliegue automático inicial (`fish`)

```fish
cd ~/practica-wordpress-ha
cp .env.example .env
sudo vmware-networks --start
vagrant up
```

### 10.2. Estado de las 8 máquinas y puertos mapeados

```fish
vagrant status
for vm in serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro proxyBBDDAlejandro serverNFSAlejandro serverweb1Alejandro serverweb2Alejandro balanceadorAlejandro
    echo "=== Puertos $vm ==="
    vagrant port $vm
end
```

![Estado de las 8 máquinas y puertos mapeados](capturas/01_status_puertos.png)

*Las 8 máquinas en estado `running (vmware_desktop)` y únicamente `balanceadorAlejandro` exponiendo `80 (guest) => 8080 (host)` hacia el equipo anfitrión.*

### 10.3. Conectividad interna (`ping` entre todas las máquinas)

```fish
for origen in balanceadorAlejandro serverweb1Alejandro serverweb2Alejandro serverNFSAlejandro proxyBBDDAlejandro serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro
    echo "=== Desde $origen ==="
    vagrant ssh $origen -c "for d in balanceadorAlejandro serverweb1Alejandro serverweb2Alejandro serverNFSAlejandro proxyBBDDAlejandro serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro; do ping -c 1 -W 1 \$d >/dev/null && printf '%s:OK ' \$d || printf '%s:FAIL ' \$d; done; echo"
end
```

![Conectividad ping entre las 8 máquinas](capturas/02_ping_red_interna.png)

*Prueba cruzada confirmando conectividad `OK` bidireccional por nombre entre todas las máquinas de la red privada.*

### 10.4. Exportación y montaje NFS en los servidores web y PHP-FPM TCP

```fish
echo "=== Exports en serverNFSAlejandro ==="
vagrant ssh serverNFSAlejandro -c "sudo exportfs -v"
echo "=== PHP-FPM TCP en serverNFSAlejandro ==="
vagrant ssh serverNFSAlejandro -c "sudo ss -tlnp | grep 9000"
echo "=== df -h en serverweb1Alejandro ==="
vagrant ssh serverweb1Alejandro -c "df -h /var/www/wordpress"
echo "=== df -h en serverweb2Alejandro ==="
vagrant ssh serverweb2Alejandro -c "df -h /var/www/wordpress"
```

![Exports NFS, socket TCP 9000 y montaje en servidores web](capturas/03_nfs_phpfpm.png)

*Exportación `/var/www/wordpress` con `root_squash` exclusiva para `192.168.56.21` y `192.168.56.22`, servicio `php-fpm8.2` escuchando en `192.168.56.20:9000` y montaje activo en ambos servidores web.*

### 10.5. Estado del clúster MariaDB Galera en los tres nodos

```fish
for db in serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro
    echo "=== $db ==="
    vagrant ssh $db -c "sudo mariadb -e \"SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_cluster_status','wsrep_local_state_comment');\" && sudo ss -tlnp | grep 3306"
end
```

![Estado del clúster Galera en los tres nodos](capturas/04_galera_estado.png)

*Confirmación en los tres nodos de `wsrep_cluster_size = 3`, `wsrep_cluster_status = Primary`, `wsrep_local_state_comment = Synced` y escucha restringida a cada IP interna en el puerto `3306`.*

### 10.6. Acceso a base de datos vía HAProxy y rechazo de acceso directo

```fish
echo "=== Consultas via HAProxy (192.168.56.30) ==="
vagrant ssh serverNFSAlejandro -c "for i in 1 2 3 4 5 6; do mariadb -h 192.168.56.30 -u wp_usuario -pEjemplo_Pass_BD_2026! -Nse 'SELECT @@hostname;'; done"
echo "=== Intento directo a serverdatosAlejandro (debe fallar) ==="
vagrant ssh serverNFSAlejandro -c "mariadb -h 192.168.56.41 -u wp_usuario -pEjemplo_Pass_BD_2026! -e 'SELECT 1;'"
```

![Balanceo HAProxy y rechazo de conexión directa al nodo Galera](capturas/05_haproxy_reparto_rechazo.png)

*Reparto secuencial entre `serverdatos2Alejandro`, `serverdatos3Alejandro` y `serverdatosAlejandro` a través de HAProxy (`192.168.56.30`), y error `1130 Host '192.168.56.20' is not allowed to connect` al intentar conectar directamente al nodo de datos.*

### 10.7. Acceso a WordPress desde el navegador del anfitrión

![Portada de WordPress desde el equipo anfitrión](capturas/06_wordpress_portada.png)

*Acceso a `http://localhost:8080` mostrando el título **Portal WordPress HA de Alejandro Duque**, el tema **Astra** y la entrada inicial publicada mediante WP-CLI.*

### 10.8. Balanceo HTTP, cabeceras `X-Backend-Server` y registros de acceso

```fish
for i in (seq 1 6)
    curl -sI http://localhost:8080 | grep -i '^X-Backend-Server'
end
echo "=== Log balanceador (upstream elegido) ==="
vagrant ssh balanceadorAlejandro -c "sudo tail -n 6 /var/log/nginx/access.log"
echo "=== Log serverweb1 (IP real del visitante, NO 192.168.56.10) ==="
vagrant ssh serverweb1Alejandro -c "sudo tail -n 4 /var/log/nginx/access.log"
```

![Cabeceras de servidor backend y logs del balanceador y web](capturas/07_balanceo_cabeceras_logs.png)

*Alternancia entre `serverweb2alejandro` y `serverweb1alejandro`, registro `upstream=192.168.56.21:80` / `192.168.56.22:80` en el log de `balanceadorAlejandro` e IP real del visitante (`172.16.66.2`) en `serverweb1Alejandro` gracias a `realip.conf`.*

### 10.9. Subida de imagen en WordPress y persistencia compartida por NFS

```fish
echo "=== Uploads en serverweb1Alejandro ==="
vagrant ssh serverweb1Alejandro -c "find /var/www/wordpress/wp-content/uploads -type f | head -n 10"
echo "=== Uploads en serverweb2Alejandro ==="
vagrant ssh serverweb2Alejandro -c "find /var/www/wordpress/wp-content/uploads -type f | head -n 10"
```

![Imagen subida en WordPress presente en ambos servidores web](capturas/08_imagen_nfs_ambos_web.png)

*Biblioteca multimedia tras subir una imagen desde el panel de WordPress y listado idéntico en `/var/www/wordpress/wp-content/uploads/2026/12/` dentro de `serverweb1Alejandro` y `serverweb2Alejandro`.*

### 10.10. Tolerancia a fallos en capa web (`serverweb1Alejandro`)

```fish
vagrant halt serverweb1Alejandro
for i in (seq 1 4)
    curl -sI http://localhost:8080 | grep -iE '^HTTP|^X-Backend-Server'
end
vagrant up serverweb1Alejandro; true
vagrant ssh serverweb1Alejandro -c "sudo systemctl restart networking && sudo mount -a && sudo systemctl restart nginx"
sleep 12
for i in (seq 1 4)
    curl -sI http://localhost:8080 | grep -iE '^HTTP|^X-Backend-Server'
end
```

![Caída y reincorporación de serverweb1Alejandro](capturas/09_failover_web.png)

*Con `serverweb1Alejandro` detenido, el balanceador redirige el 100 % de las peticiones a `serverweb2alejandro` sin error (`HTTP/1.1 200 OK`); tras arrancar de nuevo `serverweb1Alejandro`, vuelve a alternar entre ambos servidores.*

### 10.11. Replicación síncrona de entradas en los tres nodos Galera

```fish
for db in serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro
    echo "=== Entradas en $db ==="
    vagrant ssh $db -c "sudo mariadb -D wordpress -e \"SELECT ID, post_title, post_status FROM wp_posts WHERE post_type='post' AND post_status='publish';\""
end
```

![Entrada publicada replicada en los tres nodos Galera](capturas/10_replicacion_3_nodos.png)

*La entrada «Prueba replicación clúster Galera» (`ID 18`) aparece replicada inmediatamente en `serverdatosAlejandro`, `serverdatos2Alejandro` y `serverdatos3Alejandro`.*

### 10.12. Tolerancia a fallos en el clúster Galera (`serverdatos3Alejandro`)

```fish
vagrant halt serverdatos3Alejandro
# (Publicación de la entrada "Entrada con nodo 3 apagado" desde http://localhost:8080/wp-admin/)
vagrant up serverdatos3Alejandro; true
sleep 10
vagrant ssh serverdatos3Alejandro -c "sudo mariadb -e \"SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_cluster_status','wsrep_local_state_comment');\" && sudo mariadb -D wordpress -e \"SELECT ID, post_title, post_status FROM wp_posts WHERE post_type='post' AND post_status='publish';\""
```

![Caída de nodo 3, escritura y resincronización al volver](capturas/11_failover_galera.png)

*WordPress continúa operativo y permite publicar «Entrada con nodo 3 apagado» (`ID 27`) con `serverdatos3Alejandro` apagado; al volver a encenderlo, recupera estado `Primary` / `Synced` (`wsrep_cluster_size = 3`) y recibe automáticamente la nueva entrada.*

---

## 11. Cómo volver a arrancar el clúster Galera después de apagar todas las máquinas

Cuando se apagan todas las máquinas a la vez (`vagrant halt`), los tres nodos de **MariaDB Galera** se detienen y ninguno sabe quién tiene los datos más recientes. Para evitar que cada nodo arranque por su cuenta y se desincronicen (*split-brain*), Galera bloquea el arranque normal con `systemctl start mariadb` y exige **arrancar primero el último nodo que se apagó** (*bootstrap*) y unir los otros dos después:

### Procedimiento paso a paso

1. **Arrancar las redes de VMware y encender las tres VMs de base de datos:**
   ```fish
   cd ~/practica-wordpress-ha
   sudo vmware-networks --start
   vagrant up serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro; true
   ```
2. **Mirar `/var/lib/mysql/grastate.dat` en los tres nodos para ver cuál fue el último en apagarse (`safe_to_bootstrap: 1` o el `seqno` más alto):**
   ```fish
   for db in serverdatosAlejandro serverdatos2Alejandro serverdatos3Alejandro
       echo "=== $db ==="
       vagrant ssh $db -c "sudo cat /var/lib/mysql/grastate.dat"
   end
   ```
   *(Si alguno aparece con `seqno: -1` por un apagado brusco, se puede recuperar su último número con `sudo mysqld --wsrep-recover` antes de elegir el nodo principal.)*
3. **Arrancar el clúster únicamente desde ese nodo principal (por ejemplo, `serverdatosAlejandro`):**
   ```fish
   vagrant ssh serverdatosAlejandro -c "sudo systemctl restart networking && sudo sed -i 's/^safe_to_bootstrap:.*/safe_to_bootstrap: 1/' /var/lib/mysql/grastate.dat && sudo galera_new_cluster"
   ```
4. **Arrancar MariaDB en los otros dos nodos para que se unan y comprobar que el clúster está `Primary` / `Synced` (`size = 3`):**
   ```fish
   for db in serverdatos2Alejandro serverdatos3Alejandro
       vagrant ssh $db -c "sudo systemctl restart networking && sudo systemctl start mariadb"
   end
   vagrant ssh serverdatosAlejandro -c "sudo mariadb -e \"SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_cluster_status','wsrep_local_state_comment');\""
   ```
5. **Encender el resto de máquinas en orden (HAProxy, NFS + PHP-FPM, servidores web y balanceador):**
   ```fish
   vagrant up proxyBBDDAlejandro serverNFSAlejandro serverweb1Alejandro serverweb2Alejandro balanceadorAlejandro; true
   vagrant ssh proxyBBDDAlejandro -c "sudo systemctl restart networking && sudo systemctl restart haproxy"
   vagrant ssh serverNFSAlejandro -c "sudo systemctl restart networking && sudo systemctl restart php8.2-fpm nfs-kernel-server"
   for web in serverweb1Alejandro serverweb2Alejandro
       vagrant ssh $web -c "sudo systemctl restart networking && sudo mount -a && sudo systemctl restart nginx"
   end
   vagrant ssh balanceadorAlejandro -c "sudo systemctl restart networking && sudo systemctl restart nginx"
   ```

> **Importante:** Nunca ejecutes `galera_new_cluster` en más de un nodo a la vez, porque crearías clústeres separados con datos distintos (*split-brain*).

---

## 12. Alta disponibilidad en Capa 1: segundo balanceador y Keepalived (VRRP)

En la arquitectura inicial de 8 máquinas, si caía `balanceadorAlejandro`, todo el portal dejaba de responder aunque el resto de capas siguieran activas. Para eliminar ese único punto de fallo, se añade una novena máquina (**`balanceador2Alejandro`**) con la misma configuración de Nginx y se instala **Keepalived** en ambos balanceadores.

### 12.1. Qué es Keepalived y cómo funciona la IP flotante (protocolo VRRP)

**Keepalived** es un servicio de alta disponibilidad para Linux que implementa el protocolo **VRRP** (*Virtual Router Redundancy Protocol*). Permite que dos o más máquinas compartan una **IP virtual o flotante** (en esta práctica, **`192.168.56.100/24`**) que va cambiando de dueño automáticamente cuando el servidor principal falla:

1. **Roles y prioridades:** Cada miembro de la instancia VRRP (`VI_NGINX`, con identificador `virtual_router_id 51`) tiene un rol y una prioridad: **`balanceadorAlejandro`** actúa como **`MASTER`** con prioridad **`100`**, y **`balanceador2Alejandro`** como **`BACKUP`** con prioridad **`90`**.
2. **Latidos (*advertisements*):** Mientras el nodo `MASTER` está encendido y su servicio Nginx sigue vivo, envía avisos VRRP cada segundo (`advert_int 1`) al nodo `BACKUP` y mantiene asignada la IP flotante `192.168.56.100/24` sobre su interfaz `eth1`.
3. **Vigilancia de Nginx (`chk_nginx`):** El bloque `vrrp_script chk_nginx` comprueba cada 2 segundos que `nginx` está en ejecución (`/usr/bin/pgrep -x nginx`). Si el proceso Nginx se detiene aunque la VM siga encendida, o si se apaga la VM entera, `balanceador2Alejandro` deja de recibir avisos válidos y asume el rol `MASTER`, añadiendo la IP flotante `192.168.56.100/24` en su propia interfaz `eth1`.
4. **Recuperación automática al volver:** Como `balanceadorAlejandro` tiene mayor prioridad (`100` frente a `90`), al volver a arrancar recupera automáticamente la IP flotante y `balanceador2Alejandro` regresa a estado `BACKUP` sin perder la continuidad del servicio.

### 12.2. Configuración de ambos balanceadores

| Parámetro VRRP | `balanceadorAlejandro` (Principal) | `balanceador2Alejandro` (Reserva) |
| :--- | :--- | :--- |
| **Estado inicial (`state`)** | `MASTER` | `BACKUP` |
| **Prioridad (`priority`)** | `100` | `90` |
| **IP propia (`unicast_src_ip`)** | `192.168.56.10` | `192.168.56.11` |
| **Compañero (`unicast_peer`)** | `192.168.56.11` | `192.168.56.10` |
| **IP flotante (`virtual_ipaddress`)** | `192.168.56.100/24` | `192.168.56.100/24` |
| **Puerto mapeado al anfitrión** | `8080 -> 80` | Ninguno (solo red interna) |

Se ha utilizado comunicación **VRRP *unicast*** (`unicast_src_ip` y `unicast_peer`) en lugar de *multicast* para garantizar que los avisos entre `.10` y `.11` atraviesen sin bloqueos las interfaces *host-only* de VMware, y se ha activado `net.ipv4.ip_nonlocal_bind = 1` en el kernel para que Nginx pueda iniciar aunque la IP flotante no esté presente en ese momento en el nodo de reserva.

### 12.3. Comprobaciones realizadas

#### 1. IP flotante activa en el balanceador principal (`balanceadorAlejandro`)

```fish
echo "=== balanceadorAlejandro (MASTER) ==="
vagrant ssh balanceadorAlejandro -c "ip -4 addr show eth1"
echo "=== balanceador2Alejandro (BACKUP) ==="
vagrant ssh balanceador2Alejandro -c "ip -4 addr show eth1"
```

![IP flotante activa en balanceadorAlejandro (MASTER)](capturas/12_keepalived_master.png)

*`192.168.56.100/24` aparece asignada como IP secundaria en `eth1` de `balanceadorAlejandro`, mientras `balanceador2Alejandro` permanece en espera únicamente con su IP `192.168.56.11/24`.*

#### 2. Peticiones desde `serverNFSAlejandro` hacia la IP flotante

```fish
vagrant ssh serverNFSAlejandro -c "for i in 1 2 3 4 5 6; do curl -sI http://192.168.56.100 | grep -iE '^HTTP|^X-Backend-Server'; done"
```

![Peticiones desde serverNFSAlejandro a la IP flotante 192.168.56.100](capturas/13_vip_peticiones_nfs.png)

*Las peticiones enviadas desde `serverNFSAlejandro` a `http://192.168.56.100` se reparten de forma alterna entre `serverweb1alejandro` y `serverweb2alejandro`.*

#### 3. Caída del principal, salto de la IP flotante al reserva y continuidad del servicio

```fish
vagrant halt balanceadorAlejandro
sleep 3
echo "=== balanceador2Alejandro (asume MASTER con la VIP) ==="
vagrant ssh balanceador2Alejandro -c "ip -4 addr show eth1"
echo "=== Peticiones desde serverNFSAlejandro tras caer el principal ==="
vagrant ssh serverNFSAlejandro -c "for i in 1 2 3 4; do curl -sI http://192.168.56.100 | grep -iE '^HTTP|^X-Backend-Server'; done"
```

![Paso de la IP flotante a balanceador2Alejandro al apagar el principal](capturas/14_keepalived_failover.png)

*Tras detener `balanceadorAlejandro`, `balanceador2Alejandro` pasa a `MASTER`, toma la IP `192.168.56.100/24` en `eth1` y sigue repartiendo tráfico entre los dos servidores web.*

#### 4. Rearranque del balanceador principal y recuperación de la IP flotante

```fish
vagrant up balanceadorAlejandro; true
vagrant ssh balanceadorAlejandro -c "sudo ifup eth1 2>/dev/null || true; sudo systemctl restart nginx keepalived"
sleep 4
echo "=== balanceadorAlejandro (recupera MASTER y VIP) ==="
vagrant ssh balanceadorAlejandro -c "ip -4 addr show eth1"
echo "=== balanceador2Alejandro (vuelve a BACKUP sin VIP) ==="
vagrant ssh balanceador2Alejandro -c "ip -4 addr show eth1"
```

![Recuperación de la IP flotante en balanceadorAlejandro al volver a arrancarlo](capturas/15_keepalived_recuperacion.png)

*Al volver a levantar `balanceadorAlejandro` (prioridad `100`), recupera automáticamente `192.168.56.100/24` y `balanceador2Alejandro` vuelve a estado `BACKUP`.*

---

## 13. Screencast demostrativo

Se adjuntan las dos grabaciones demostrativas realizadas siguiendo en orden cada punto de los enunciados:

* **Práctica 2 — Infraestructura completa de 4 capas (12 puntos, 8 min 33 s):** [Ver vídeo de la infraestructura completa (`screencast/wordpress-ha.mp4`)](screencast/wordpress-ha.mp4)
* **Ampliación opcional — Segundo balanceador y Keepalived con IP flotante (6 puntos, 3 min 21 s):** [Ver vídeo de Keepalived e IP flotante (`screencast/keepalived.mp4`)](screencast/keepalived.mp4)

---

## 14. Incidencias encontradas y soluciones aplicadas

### Incidencia 1: Corte de sesión SSH durante `vagrant up` tras reiniciar una VM en VMware Workstation

![Corte SSH en vagrant up al reconfigurar adaptadores](capturas/error01_reinicio_red_vmware.png)

![Interfaz eth1 caída y error de montaje NFS](capturas/error02_eth1_sin_ip.png)

* **Diagnóstico:** Al volver a arrancar `serverweb1Alejandro` tras apagarlo en la prueba de tolerancia a fallos, Vagrant intentó reconfigurar los adaptadores de red (`Configuring network adapters within the VM...`) y cerró de golpe la sesión SSH (`The SSH connection was unexpectedly closed by the remote end`), dejando la interfaz privada `eth1` sin IP (`192.168.56.21`) y provocando que no se montase `/var/www/wordpress`.
* **Solución:** Comprobé que `/etc/network/interfaces` seguía teniendo `eth1`, reinicié la red, volví a montar NFS con `mount -a` y reinicié Nginx, con lo que `serverweb1Alejandro` volvió a responder al momento:
  ```fish
  vagrant ssh serverweb1Alejandro -c "sudo systemctl restart networking && sudo mount -a && sudo systemctl restart nginx"
  ```

### Incidencia 2: Permiso denegado al leer `/var/log/nginx/access.log` con el usuario `vagrant`

* **Diagnóstico:** Los logs de Nginx en Debian 12 pertenecen a `www-data:adm`, así que al ejecutar `tail -n 6 /var/log/nginx/access.log` como `vagrant` devolvió `Permission denied`.
* **Solución:** Leí los registros usando `sudo tail -n 6 /var/log/nginx/access.log` tanto en `balanceadorAlejandro` como en `serverweb1Alejandro`.

### Incidencia 3: Interfaz de WordPress mostrada en inglés en el panel de administración

* **Diagnóstico:** Aunque `provision/nfs.sh` lanza `wp language core install es_ES --activate`, el panel de WordPress se quedó en inglés (`Posts`, `Media Library`), aunque tanto el título como las entradas sí estaban en español.
* **Solución:** Para cambiar el idioma del sitio a español con WP-CLI hay que instalar el paquete y activarlo explícitamente con `wp site switch-language`:
  ```fish
  vagrant ssh serverNFSAlejandro -c "sudo -u www-data wp --path=/var/www/wordpress language core install es_ES && sudo -u www-data wp --path=/var/www/wordpress site switch-language es_ES"
  ```

---

## 15. Decisiones técnicas, bibliografía y uso de Inteligencia Artificial

### Decisiones técnicas adoptadas

| Aspecto | Decisión aplicada | Justificación técnica |
| :--- | :--- | :--- |
| **Proveedor y caja base** | `vmware_desktop` + `generic/debian12` + `rsync` | Entorno que uso en CachyOS Linux; `rsync` asegura que `/vagrant` no quede vacío |
| **Lecturas consistentes en SQL** | `wsrep_sync_wait=1` en Galera | Evita ver datos desactualizados al repartir consultas entre nodos distintos |
| **Seguridad NFS y PHP-FPM** | `root_squash` en `/etc/exports` y `listen.allowed_clients` | Permite acceso NFS y PHP-FPM TCP solo desde `192.168.56.21` y `192.168.56.22` |
| **Trazabilidad en logs y cabeceras** | `log_format balanceador`, `realip.conf` y `X-Backend-Server` | Muestra el backend usado en el balanceador y la IP real del cliente en los servidores web |
| **Keepalived en VMware** | VRRP *unicast*, `chk_nginx` e `ip_nonlocal_bind = 1` | Evita problemas de *multicast* en redes privadas y vigila tanto la VM como el proceso Nginx |
| **Arranque tras reinicio** | Archivos `wait-network.conf` y `wait-nfs.conf` en `systemd` | Evita que los servicios fallen al arrancar antes de tener red o NFS montado |

### Referencias técnicas

* [Documentación oficial de Vagrant (Multi-Machine y VMware Provider)](https://developer.hashicorp.com/vagrant/docs)
* [Documentación oficial de Nginx (`ngx_http_upstream_module` y `ngx_http_realip_module`)](https://nginx.org/en/docs/)
* [Documentación oficial de Keepalived (`keepalived.conf(5)` y VRRP)](https://keepalived.org/manpage.html)
* [Documentación oficial de PHP-FPM (`listen.allowed_clients`)](https://www.php.net/manual/es/install.fpm.configuration.php)
* [Documentación de Linux NFS (`exports(5)` y `root_squash`)](https://manpages.debian.org/bookworm/nfs-kernel-server/exports.5.en.html)
* [Documentación oficial de HAProxy (`mysql-check` y modo TCP)](https://docs.haproxy.org/)
* [Documentación oficial de MariaDB Galera Cluster](https://mariadb.com/kb/en/galera-cluster/)
* [Documentación oficial de WP-CLI](https://wp-cli.org/)

### Uso de herramientas de Inteligencia Artificial

| Herramienta | Propósito en la práctica | Fecha |
| :--- | :--- | :--- |
| **Gemini** | Apoyo en el diseño del `Vagrantfile` multi-máquina y depuración de scripts de aprovisionamiento (`Galera`, `HAProxy`, `NFS`, `PHP-FPM`, `Nginx`), y diagnóstico de incidencias de red en VMware. | Diciembre de 2026 |
