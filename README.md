# Detectar USB

Script en Bash para Linux que detecta las memorias USB conectadas y,
solo con permiso expreso del usuario, puede formatearlas cifradas.

**Creado por Tinnovo.**

## Qué hace

- Detecta las memorias y discos USB conectados.
- Si no hay ninguna, se queda esperando hasta que se conecte una.
- Al detectarla, **pide permiso antes de formatear**. Sin un «s»
  expreso no toca nada.
- Antes de borrar, muestra el modelo, el tamaño y el número de serie
  de la memoria y pide una segunda confirmación escribiendo el nombre
  del dispositivo (por ejemplo, `sdb`).
- Nunca formatea el disco donde está el sistema en marcha.
- Si se lanza con doble clic sin terminal, abre una terminal
  automáticamente y se ejecuta dentro de ella.

## Formatos

1. **ext4 cifrado con LUKS2 (solo Linux, recomendado).** Se cifra
   todo el volumen, así que cada archivo que se copie después queda
   cifrado automáticamente, sin cifrarlo uno a uno. Al conectar la
   memoria, Linux pedirá la contraseña de cifrado para abrirla.
2. ext4 sin cifrar (solo Linux).
3. exFAT sin cifrar (Linux y Windows).

> **Aviso:** formatear borra todo el contenido de la memoria.
> Si olvidas la contraseña de cifrado LUKS, los archivos no se
> podrán recuperar.

## Requisitos

En Debian/Ubuntu:

```bash
sudo apt install util-linux fdisk exfatprogs e2fsprogs cryptsetup
```

## Uso

```bash
chmod +x detectar-usb.sh
./detectar-usb.sh                  # Espera si no hay ninguna USB
./detectar-usb.sh --una-vez        # Solo comprueba una vez
./detectar-usb.sh --sin-formatear  # Solo detecta, no ofrece formatear
```

### Doble clic

Guarda `detectar-usb.sh` en tu carpeta personal y
`detectar-usb.desktop` en el Escritorio. Aparecerá un icono
**Detectar USB**; si el sistema lo pide, pulsa una vez
«Permitir ejecutar». Con doble clic se abre la terminal
automáticamente.
