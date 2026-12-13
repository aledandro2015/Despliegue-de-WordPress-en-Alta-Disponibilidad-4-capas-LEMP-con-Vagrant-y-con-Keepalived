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
