# Prueba de ICM con UTM en macOS

La política permite loopback y TCP 8080 hacia la IPv4 de ICMd. Solo
añade SSH (TCP 22) a una VM de UTM con QEMU autorizada por UUID. No
autoriza la subred completa. Las direcciones y los puentes pueden cambiar.

## Vista previa sin cambiar la red

Desde la raíz de ICM, selecciona el paquete de la VM autorizada.
En este ejemplo se llama `kali.utm`.

```bash
vm="$HOME/Library/Containers/com.utmapp.UTM/Data/Documents/kali.utm"
uuid=$(plutil -extract Information.UUID raw "$vm/config.plist")
icmd=$(cat "$HOME/.ICMd_ip.txt")
.bin/internet_disable.sh --preview "$icmd" "$uuid"
```

Comprueba que la IP de ICMd sea la esperada. Si reside en este mismo
Mac, la ruta puede ser `lo0`. Con la VM en Shared, la vista previa
debe omitir SSH.

1. Apaga la VM. En UTM configura un único adaptador **Host Only**.
   Desactiva los adaptadores adicionales y arranca de nuevo.
2. Confirma la nueva IPv4 desde la consola de la VM. Antes de bloquear
   la red, establece una conexión SSH local para poblar la caché ARP.
   Cierra la conexión y repite la vista previa.
3. Comprueba que aparece una sola regla TCP 22 con la IP observada.
   Sin coincidencia de UUID, MAC, ruta y puente exclusivo de un solo
   miembro `vmenet`, ICM omite la excepción. La detección requiere UTM
   en `/Applications/UTM.app` y el proceso QEMULauncher de macOS.

## Autorizar y probar desde la consola local

Un administrador registra la identidad después de comprobarla. El
comando reemplaza cualquier autorización previa de ICM en ese archivo.

```bash
printf '%s\n' "$uuid" | sudo tee /etc/icm-utm.uuid >/dev/null
sudo chown root:wheel /etc/icm-utm.uuid
sudo chmod 644 /etc/icm-utm.uuid
.bin/internet_disable.sh --preview "$icmd"
```

**Guarda tu trabajo antes de activar el bloqueo.** La activación y los
cambios de política base vacían la tabla de estados de PF del sistema.
Esto puede interrumpir otras conexiones. Evita probar por acceso remoto.

Usa ICM con ICMd como de costumbre para revisar la política en cada
ciclo. Para una prueba puntual, estos comandos aplican y retiran las
reglas sin iniciar la captura de evidencias de ICM.

```bash
sudo .bin/internet_disable.sh "$icmd"
sudo pfctl -a com.apple/000.ICM -vvsr
sudo pfctl -a com.apple/000.ICM -s labels
```

ICM coloca las excepciones antes del bloqueo general y usa `quick` para
que la primera coincidencia sea definitiva. Al activar o recargar la
política, intenta abrir TCP a `1.1.1.1:443` sin DNS ni envío de datos.
Si la conexión abre o el contador `ICM_PROBE` no aumenta, ICM informa
un error y deja las reglas instaladas hasta que ejecutes la retirada.
Sin ruta IPv4 puede faltar esa confirmación. La prueba cubre ese destino
IPv4. Verifica por separado la navegación, IPv6 y los proxies locales.

Comprueba SSH a la VM e ICMd. Verifica que no haya salida hacia
Internet u otros equipos desde el Mac y desde la VM. En la prueba
puntual hay que repetir la activación tras cualquier cambio de red.
Para finalizar, incluso si el monitor informó de un error, ejecuta

```bash
sudo .bin/internet_enable.sh
```

Para revocar la autorización, deja vacío el archivo mediante
`sudo tee /etc/icm-utm.uuid </dev/null` y vuelve a aplicar la política.
El monitor revisa cambios en cada ciclo, sin garantía de respuesta inmediata.

## Límites

La detección usa argumentos del proceso y tablas de red locales. No
autentica criptográficamente al invitado. Un usuario administrador puede
alterar el filtro, la VM o el programa. Controla el acceso administrativo,
la identidad de ICMd y los servicios de reenvío del servidor. Para un examen,
aplica también el aislamiento en la red externa. El filtrado de IP y puerto
no comprueba qué protocolo transporta una conexión permitida.

La versión actual usa el ancla dinámica `com.apple/000.ICM` y requiere
que PF ya incluya `com.apple/*`. No elimina entradas heredadas de
`blockall` en `/etc/pf.conf`. Comprueba esas entradas si usaste la versión
anterior. Si aún hay una sesión de `com.apple/zzz.ICM`,
detén el monitor y ejecuta `INTERNET_ENABLE` antes de reiniciar ICM.

Ejecuta `tests/macos-pf.sh` para probar la lógica con datos simulados
y el analizador de sintaxis real de PF sin aplicar reglas.
