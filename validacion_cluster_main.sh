#!/bin/bash
OK="\e[32mOK\e[0m"
FAIL="\e[31mERROR\e[0m"
FATALFAIL="\e[31mERROR FATAL\e[0m"
WARN="\e[33mWARNING\e[0m"
CONTROLIP="10.22.132.1/24"
KEY_SIZE=512
ALMACENAMIENTO="10.22.122.10"
NODO1="10.22.122.11"
NODO2="10.22.122.12"
NODO1HN="nodo1.vpd.com"
NODO2HN="nodo2.vpd.com"
HOSTSCORE=0
NODOINDSCORE=0
NODO2SCORE=0
FINALSCORE=0
IMG="/var/lib/libvirt/images/vol2_p6.img"

# Validar como root
if [[ $EUID -ne 0 ]]; then
  echo -e "Por favor, ejecuta el script como root o con sudo. $FATALFAIL"
  exit 1
fi

echo -e "\e[1;34mValidando instalación y estado de servicios del clúster en el anfitrion:\e[0m"

check_service() {
  systemctl is-active --quiet "$1" && echo -e "Servicio $1 activo $OK" || echo -e "Servicio $1 no está activo $FAIL"
}

waiting(){
    TIEMPO=$1
    for (( i=TIEMPO; i>=0; i-- )); do
        echo -ne "\r\tEsperando un tiempo prudencial a que cargen los servicios: ${i}s "
        sleep 1
    done
}

check_enable() {
  systemctl is-enabled --quiet "$1" && echo -e "Servicio $1 habilitado $OK" || echo -e "Servicio $1 no está habilitado $FAIL"
}

check_installed() {
  rpm -q "$1" &> /dev/null && echo -e "Paquete $1 instalado $OK" || echo -e "Paquete $1 NO está instalado $FAIL"
}
check_iface() {
	SCORE=0
	TMP=$(virsh net-info $1 | grep Autoinicio | tr -s " " | cut -d" " -f2)
	if [[ $TMP == "si" ]]; then
		echo -e "\t\t·Interfaz configurada para el autoinicio $OK"
		((SCORE++))
	else
		echo -e "\t\t·Interfaz no configurada para autoarranque $WARN"
	fi
	TMP=$(virsh net-info $1 | grep Activar | tr -s " " | cut -d" " -f2)
	if [[ $TMP == "si" ]]; then
		echo -e "\t\t·Red activa $OK"
		((SCORE++))
	else
		echo -e "\t\t·Red no activa $WARN"
		echo -e "\t\t \e[33mArrancando red...\e[0m"
		if virsh net-start $1 &> /dev/null; then
			echo -e "\t\t Red activada con exito $OK"
			((SCORE++))
		else
			echo -e "\t\t Error al activar la red $FAIL"
		fi
	fi
	IP=$(nmcli device show $2 | grep IP4.ADDRESS | tr -s " " | cut -d" " -f2)
	if [[ $IP == $CONTROLIP ]]; then
		echo -e "\t\t·IP de la interfaz correcta $OK"
		((SCORE++))
	else
		echo -e "\t\t·IP de la interfaz incorrecta $FAIL"
	fi
	if (( SCORE >= 2 )); then
		echo -e "\t\e[32mValidación de interfaz superada: Nota propuesta $SCORE/3\e[0m"
		HOSTSCORE=$((HOSTSCORE + SCORE))
		
	else
		echo -e "\t\e[31mValidación de interfaz No superada: Nota propuesta $SCORE/3\e[0m"
		exit 1
	fi
}

check_fence(){
	SCORE=0
	if cat "/etc/fence_virt.conf" | grep "interface = \"$1\"" &> /dev/null; then
	echo -e "\t\t·Interfaz correctamente integrada en el fichero $OK"
	((SCORE++))
	else
	echo -e "\t\t·Interfaz no integrada en el fichero $FAIL"
	exit 1
	fi
	KEY=$(cat "/etc/fence_virt.conf" | grep "key_file" | cut -d" " -f3 | tr -d \" | tr -d ";")
	if [ -f $KEY ]; then
    		echo -e "\t\t·El fichero de clave existe $OK"
    		((SCORE++))
    		SIZE=$(stat -c%s "$KEY") 
		if [ "$SIZE" -eq $KEY_SIZE ]; then
    			echo -e "\t\t·La llave es correcta $OK"
    			((SCORE++))
		else
    			echo -e "\t\t·La llave no es correcta $FAIL"
		fi
	else
    		echo -e "\t\t·El fichero no existe $FATALFAIL"
    		exit 1
	fi
	if (( SCORE >= 2 )); then
		echo -e "\t\e[32mValidación de fenced superada: Nota propuesta $SCORE/3\e[0m"
		HOSTSCORE=$((HOSTSCORE + SCORE))
	else
		echo -e "\t\e[31mValidación de fenced No superada: Nota propuesta $SCORE/3\e[0m"
		exit 1
	fi
}

boot_up_systems(){
VM_NAME=$1
IP_VM=$2
TIMEOUT=100
if ! virsh domstate "$VM_NAME" &>/dev/null; then
	echo -e "La máquina virtual $VM_NAME no existe $FATALFAIL"
	exit 1
else
	if [[ $(virsh domstate "$VM_NAME" | grep ejecutando) == "ejecutando" ]]; then
		echo -e "\t\t·La máquina virtual $VM_NAME ya se está ejecutando $WARN"
		echo -e "\t\t Desea apagar la máquina? [y]es [n]o" 
		read -p $'\t\t> ' respuesta
    		case "$respuesta" in
        		y|Y|yes|YES)
        			virsh shutdown "$VM_NAME" &>/dev/null
        			echo -e -n "\t\tApagando máquina $VM_NAME..."
        			TIMEOUT=200
        			while virsh domstate "$VM_NAME" | grep ejecutando &>/dev/null; 
        			do
        				if (( TIMEOUT <= 0 )); then
        					echo -e "\t\t·La máquina virtual ha sobrepasado el tiempo de espera de apagado, destruyendo..."
        					virsh destroy "$VM_NAME"
        				fi
        				(( TIMEOUT-- ))
  					sleep 1
  					echo -n "."
				done
            			;;
        		*)
            			echo -e "\t\tMaquina $VM_NAME Encendida. $OK"
            			return
            			;;
    		esac
		
	fi
  echo -e -n "\t\t·Encendiendo $VM_NAME..."
  virsh start "$VM_NAME" &>/dev/null
	until ping -c1 "$IP_VM" &>/dev/null; do
  		sleep 0.1
  		echo -n "."
	done
  echo -e " $VM_NAME está ahora en ejecución. $OK"
fi

}

check_httpd(){
	if curl $1 &> /dev/null ; then
		echo -e "\t\tLa conexion a http funciona correctamente $OK"
		FINALSCORE=$((FINALSCORE + 1))
	else
		echo -e "\t\tLa conexion a http no funciona $FAIL"
	fi
}

Validate_Node(){
	ssh "root@$1" "bash -s -- $2" < ./validacion_cluster.sh | sed 's/^/\t\t/'
	if [ ${PIPESTATUS[0]} -eq 0 ];
	then
	echo -e "\t\e[32mValidación de $2 SUPERADA: Nota propuesta 1/1\e[0m"
		NODOINDSCORE=$(( NODOINDSCORE + 1 ))
	else
		echo -e "\t\e[31mValidación de $2 Fallida: Nota propuesta 0/1\e[0m"
	fi
}

Validate_Cluster(){
	ssh "root@$1" "bash -s -- $2" < ./validacion_cluster2.sh | sed 's/^/\t/'
	if [ ${PIPESTATUS[0]} -eq 0 ];
	then
	echo -e "\t\e[32mValidación de cluster SUPERADA: Nota propuesta 1/1\e[0m"
		FINALSCORE=5
	else
		echo -e "\t\e[31mValidación de cluster Fallida: Nota propuesta 0/1\e[0m"
	fi
}


# 1. Validar servicios esenciales
echo -e "\n\e[1;34mValidación del Host Anfitrion\e[0m"
for svc in fence-virt fence-virtd fence-virtd-multicast; do
  check_installed $svc
done
for svc in fence_virtd; do
  check_service $svc
done
for svc in fence_virtd; do
  check_enable $svc
done


if [ -f "$IMG" ]; then
    # Comprobar el formato de la imagen usando qemu-img
    FORMAT=$(qemu-img info $IMG | grep format | cut -d" " -f3)
    if [ "$FORMAT" == "raw" ]; then
    	if virsh vol-info /var/lib/libvirt/images/vol2_p6.img | grep "Capacidad" | tr -s " " | cut -d" " -f2,3 | grep "1,00 GiB" &>/dev/null; then
        	echo -e "vol2_p6.img existe, es de tipo RAW y tiene 1GiB de capacidad $OK"
        else
        	echo -e "vol2_p6.img existe, es de tipo RAW pero no cumple con la capacidad $FAIL"
        fi
    else
        echo -e "vol2_p6.img existe pero NO es de tipo RAW (es $FORMAT). $FAIL"
    fi
else
    echo -e "vol2_p6.img NO existe. $FATALFAIL"
fi

# 2. Validar clave del cluster, fichero fenced e interfaz cluster
echo -e "\n\e[1;34mValidación de la red Control:\e[0m"
if virsh net-info Control >/dev/null 2>&1; then	
INTERFAZ=$(virsh net-info Control | tail -n2 | head -n 1 | tr -s ' ' | cut -d " " -f 2)
echo -e "\tInterfaz encontrada: $INTERFAZ $OK"
echo -e "\t\e[1;34mComenzando verificación de la red:\e[0m"
check_iface Control $INTERFAZ
echo -e "\n\t\e[1;34mValidación de fichero fence:\e[0m"
check_fence $INTERFAZ

else
	echo -e "Validación de Interfaz incorrecta, INTERFAZ NO ENCONTRADA $FATALFAIL"
	exit 1
fi

echo -e "\t\e[1;34mArrancando MV para la validación\e[0m"
boot_up_systems "Almacenamiento" "10.22.122.10"
boot_up_systems "Nodo1" "10.22.122.11"
boot_up_systems "Nodo2" "10.22.122.12"
waiting 15
echo -e -n "$OK\n"
if (( HOSTSCORE > 5 )); then
echo -e "\e[32m__________________________________________________________________\e[0m"
echo -e "\e[32m|Validación del host Anfitrión SUPERADA: Nota propuesta $HOSTSCORE/6       |\e[0m"
echo -e "\e[32m|_________________________________________________________________|\e[0m"
else
echo -e "\e[31m__________________________________________________________________\e[0m"
echo -e "\e[31mValidación del host Anfitrión FALLIDA: Nota propuesta $HOSTSCORE/6         |\e[0m"
echo -e "\e[31m|_________________________________________________________________|\e[0m"
fi

echo -e "\n\n\e[1;34mValidando Nodos individuales\e[0m"
echo -e "\t\e[1;34mValidando Nodo1\e[0m"
Validate_Node $NODO1 $NODO1HN
echo -e "\t\e[1;34mValidando Nodo2\e[0m"
Validate_Node $NODO2 $NODO2HN

if (( NODOINDSCORE > 1 )); then
echo -e "\e[32m__________________________________________________________________\e[0m"
echo -e "\e[32m|Validación de los Nodos SUPERADA: Nota propuesta $NODOINDSCORE/2         |\e[0m"
echo -e "\e[32m|_________________________________________________________________|\e[0m"
else
echo -e "\e[31m__________________________________________________________________\e[0m"
echo -e "\e[31mValidación de los Nodos FALLIDA: Nota propuesta $NODOINDSCORE/2           |\e[0m"
echo -e "\e[31m|_________________________________________________________________|\e[0m"
fi

echo -e "\n\n\e[1;34mValidando Cluster\e[0m"
Validate_Cluster $NODO1 $NODO1HN
echo -e "\t\e[1;34mValidando acceso a HTTP a desde el anfitrion\e[0m"
check_httpd "192.168.140.253"
echo -e "\e[1m\e[4m\nValidación finalizada\e[0m"
((FINALSCORE = FINALSCORE + HOSTSCORE + NODOINDSCORE + NODO2SCORE))
if (( FINALSCORE > 12 )); then
echo -e "\e[32m__________________________________________________________________\e[0m"
echo -e "\e[32m|Validación SUPERADA: Nota propuesta $FINALSCORE/14                        |\e[0m"
echo -e "\e[32m|_________________________________________________________________|\e[0m"
else
echo -e "\e[31m__________________________________________________________________\e[0m"
echo -e "\e[31mValidación NO SUPERADA: Nota propuesta $FINALSCORE/2                       |\e[0m"
echo -e "\e[31m|_________________________________________________________________|\e[0m"
fi
exit 0
