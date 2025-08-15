#!/bin/bash
OK="\e[32mOK\e[0m"
FAIL="\e[31mFAIL\e[0m"
NOTAPROPUESTA=0

check() {
  echo -n -e "$1... "
  eval "$2" &>/dev/null && echo -e "$OK" && let NOTAPROPUESTA=$NOTAPROPUESTA+1 || echo -e "$FAIL"
}
check_httpd(){
	if curl $1 &> /dev/null ; then
		echo -e -n " $OK"
		HOSTSCORE=$((HOSTSCORE + 1))
	else
		echo -e -n " $FAIL"
	fi
}

# 1. Validar autenticación entre nodos
echo -e "\n\e[1;34mValidar autenticación entre nodos:\e[0m"
NODES_AUTH=$(pcs status nodes | grep -c "Online:")
if (( NODES_AUTH > 1));then
	echo -e "\tNodos autenticados: $NODES_AUTH $OK"
else
	echo -e "\tNodos autenticados: $NODES_AUTH $FAIL"
fi
if [ "$NODES_AUTH" -ge 2 ]; then
  echo -e "\tLos 2 nodos estan online $OK"
  (( NOTAPROPUESTA++ ))
else
  echo -e "\tFaltan nodos online $FAIL"
fi

if (($NOTAPROPUESTA > 0)); then
	echo -e "\e[32mValidación de autenticación SUPERADA: Nota propuesta $NOTAPROPUESTA/1\e[0m"
else
	echo -e "\t\e[31mValidación de autenticación Fallida: Nota propuesta $NOTAPROPUESTA/1\e[0m"
fi


echo -e "\n\e[1;34mValidar recursos del cluster:\e[0m"
pcs resource list httpd | grep -q httpd &>/dev/null && echo -e "\tRecurso 'httpd' creado $OK" && ((NOTAPROPUESTA++)) || echo -e "\tRecurso 'httpd' NO está creado $FAIL"
pcs status resources | grep -q "Started" &>/dev/null && echo -e "\tRecurso 'httpd' está en ejecución $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'httpd' no está en ejecución $FAIL"
pcs status resources | grep -q Apache_LVM &>/dev/null && echo -e "\tRecurso 'Apache_LVM' creado $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_LVM' NO está creado $FAIL"
pcs status resources | grep "Apache_LVM" | grep "Started" &>/dev/null && echo -e "\tRecurso 'Apache_LVM' está en ejecución $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_LVM' no está en ejecución $FAIL"
pcs status resources | grep -q Apache_FS &>/dev/null && echo -e "\tRecurso 'Apache_FS' creado $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_FS' NO está creado $FAIL"
pcs status resources | grep "Apache_FS" | grep "Started" &>/dev/null && echo -e "\tRecurso 'Apache_FS' está en ejecución $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_FS' no está en ejecución $FAIL"

pcs status resources | grep -q Apache_IP &>/dev/null && echo -e "\tRecurso 'Apache_IP' creado $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_IP' NO está creado $FAIL"
pcs status resources | grep "Apache_IP" | grep "Started" &>/dev/null && echo -e "\tRecurso 'Apache_IP' está en ejecución $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_IP' no está en ejecución $FAIL"

pcs status resources | grep -q Apache_Script &>/dev/null && echo -e "\tRecurso 'Apache_Script' creado $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_Script' NO está creado $FAIL"
pcs status resources | grep "Apache_Script" | grep "Started" &>/dev/null && echo -e "\tRecurso 'Apache_Script' está en ejecución $OK" && ((NOTAPROPUESTA++))  || echo -e "\tRecurso 'Apache_Script' no está en ejecución $FAIL"

if (($NOTAPROPUESTA > 8)); then
	echo -e "\e[32mValidación de recursos SUPERADA: Nota propuesta $NOTAPROPUESTA/11\e[0m"
else
	echo -e "\t\e[31mValidación de recursos Fallida: Nota propuesta $NOTAPROPUESTA/11\e[0m"
fi

# 4. Validar fencing
echo -e "\e[1;34m\nVerificando configuración de fencing\e[0m"
pcs stonith &> /dev/null
if [ $? -eq 0 ]; then
  echo -e "\tDispositivo STONITH configurado: $OK"
else
  echo "\tNo se encontró configuración STONITH $FAIL"
fi
test -f /etc/fence_virt.conf && echo -e "\t/etc/fence_virt.conf existe $OK" || echo -e "\tNo se encontró /etc/fence_virt.conf $FAIL"

# 6. Verificar habilitación al arranque
echo -e "\e[1;34m\nVerificando servicios en arranque\e[0m"
for svc in corosync pacemaker pcsd; do
  systemctl is-enabled --quiet $svc && echo -e "\t$svc habilitado al arranque $OK" || echo -e "\t$svc NO está habilitado al arranque $FAIL"
done
systemctl is-enabled --quiet $svc && echo -e "\t$svc habilitado al arranque $OK" || echo -e "\t$svc NO está habilitado al arranque $FAIL"

echo -e "\e[1;34m\nVerificando funcionalidad de cluster\e[0m"
NODO=$(pcs resource status | grep "Apache_Script" | tr -s " " | cut -d" " -f5)
HOST=$(hostname)
echo -e -n "\tVerificando http con servidor activo $NODO"
check_httpd "192.168.140.253"
if [[ $NODO == $HOST ]]; then 
	echo -e "\e[1;34m\n\tVerificando servicios del cluster\e[0m"
  	check "\t\tapacheLV montado en /var/www" "mount | grep -q '/var/www'"
  	check "\t\tindex.html existe y contiene 'Enhorabuena'" "grep -q 'Enhorabuena' /var/www/html/index.html"
 	check "\t\tcontextos SELinux correctos" "ls -Z /var/www/html/index.html | grep -q 'httpd_sys_content_t'" 	
fi

echo -n -e "\n\tDejando el nodo $NODO en standby"
pcs node standby $NODO && echo -e " $OK" || echo -e " $FAIL"
echo -n -e "\n\tEsperando arranque de nodo complementario"
TIMEOUT=20
until pcs resource status | grep "Apache_Script" | tr -s " " | grep "Started" &>/dev/null 
do
((TIMEOUT--))
printf "."
sleep 1
if ((TIMEOUT <= 0)); then
	echo -n -e " ERROR AL CAMBIAR DE NODO $FAIL"
	exit 1
fi
done
if ((TIMEOUT > 0)); then
	echo -e " $OK"
fi

NODO2=$(pcs resource status | grep "Apache_Script" | tr -s " " | cut -d" " -f5)
if [[ $NODO2 == $HOST ]]; then 
	echo -e "\e[1;34m\n\tVerificando servicios del cluster\e[0m"
  	check "\t\tapacheLV montado en /var/www" "mount | grep -q '/var/www'"
  	check "\t\tindex.html existe y contiene 'Enhorabuena'" "grep -q 'Enhorabuena' /var/www/html/index.html"
 	check "\t\tcontextos SELinux correctos" "ls -Z /var/www/html/index.html | grep -q 'httpd_sys_content_t'"
fi
echo -e -n "\tVerificando http con servidor activo $NODO2"
check_httpd "192.168.140.253"
echo -n -e "\n\tDevolviendo al nodo $NODO a su estado original"
pcs node unstandby $NODO && echo -e " $OK"

echo -e "\nValidación finalizada."
exit 0


