#!/bin/bash

# Colores
OK="\e[32mOK\e[0m"
FAIL="\e[31mFAIL\e[0m"
NOTAPROPUESTA=0
check() {
  echo -n -e "$1... "
  eval "$2" &>/dev/null && echo -e "$OK" && let NOTAPROPUESTA=$NOTAPROPUESTA+1 || echo -e "$FAIL"
}
check_service() {
  systemctl is-active --quiet "$1" && echo -e "Servicio $1 activo $OK" || echo -e "Servicio $1 no está activo $FAIL"
}

check_enable() {
  systemctl is-enabled --quiet "$1" && echo -e "Servicio $1 habilitado $OK" || echo -e "Servicio $1 no está habilitado $FAIL"
}
check_installed() {
  rpm -q "$1" &> /dev/null && echo -e "Paquete $1 instalado $OK" || echo -e "Paquete $1 NO está instalado $FAIL"
}

# Parámetros
HOSTNAME_EXPECTED=$1

echo "== Validación de $HOSTNAME_EXPECTED =="

# 1. Comprobar nombre de host
check "Hostname correcto" "[[ \$(hostname -f) == $HOSTNAME_EXPECTED ]]"

# 2. Comprobar interfaces de red
check "Interfaz a red Almacenamiento (10.22.122.X)" "ip a | grep -q '10.22.122.'"
check "Interfaz a red NAT Cluster" "ip a | grep -q '192.168.'"
check "Interfaz a red Control (solo Nodo1/Nodo2)" "hostname | grep -q nodo && ip a | grep -q '10.22.132.' || true"

# 3. Comprobar /etc/hosts
for host in almacenamiento.vpd.com nodo1.vpd.com nodo2.vpd.com; do
  check "/etc/hosts contiene $host" "grep -q $host /etc/hosts"
done

# 4. Comprobar conectividad por ping
for ip in 10.22.122.10 10.22.122.11 10.22.122.12 10.22.132.11 10.22.132.12; do
  [[ $ip == "10.22.132."* && $HOSTNAME_EXPECTED == "almacenamiento.vpd.com" ]] && continue
  check "Ping a $ip" "ping -c 1 -W 1 $ip"
done

# 5. Verificar acceso a gateway
for gw in 10.22.122.1 10.22.132.1; do
  ip a | grep -q "${gw%.*}" && check "Ping a gateway $gw" "ping -c 1 -W 1 $gw"
done

# 6. Verificar Apache (solo en Nodo1 y Nodo2)
if [[ $HOSTNAME_EXPECTED =~ nodo[12] ]]; then
  check "Apache instalado" "rpm -q httpd"
  check "Apache deshabilitado en arranque" "! systemctl is-enabled httpd"
  
  check "Apache se inicia manualmente" "! systemctl is-enable httpd"
  
fi


for svc in corosync pacemaker pcs; do
  check_installed $svc
done
for svc in corosync pacemaker pcsd; do
  check_service $svc
done



echo "== Validación finalizada para $HOSTNAME_EXPECTED, Nota propuesta: $NOTAPROPUESTA/17 =="
if (( NOTAPROPUESTA < 15 )) ;then
exit 1
fi
exit 0

