# Mail

Un programa de correo electrónico para [NEXTSPACE](https://github.com/trunkmaster/nextspace), hecho con GNUstep, con
el aspecto y las costumbres del Mail de NeXT y lo que necesita el correo de hoy.

> 🌐 [English version](README.md)

---

## Qué hace

- Varias cuentas en una ventana, por IMAP y SMTP, siempre con la conexión cifrada
- Los mensajes escritos como una página se ven así, sin ejecutar programas que traigan dentro y sin pedir imágenes a
  nadie hasta que tú lo digas, para un mensaje, siempre para un dominio o
  para todos
- Escribir, responder, responder a todos y reenviar, con archivos adjuntos, borradores y una firma para cada cuenta
- Una libreta de direcciones que completa a quién escribes y se llena sola con las personas a las que has escrito
- Marcar, borrar y mover los mensajes, uno o varios, también arrastrándolos a un buzón; lo movido se puede deshacer
- Vaciar la papelera, con una pregunta antes
- Llevar a *Junk* el correo basura, y devolver lo que no lo es
- Reglas que ordenan lo que llega, por el remitente, el destinatario o el asunto
- El correo nuevo se ve al momento, si el servidor sabe avisar (IDLE), y cada cinco minutos si no sabe
- El icono dice cuántos mensajes hay sin leer, y dos sonidos avisan de que llegó o se envió correo; se pueden apagar
- Lo leído se queda en el equipo y se vuelve a ver sin conexión
- Antes de abrir un enlace en el navegador, Mail dice a dónde va de verdad y pregunta
- Buscar mensajes por nombres, asuntos y palabras de dentro; ver todas las cabeceras o el código de un mensaje
- Agrupar los mensajes que se responden unos a otros (*Mailbox*, *Group Conversations*)

---

## Capturas

![Los buzones, los mensajes y el que se lee](Screenshots/Message.png)

![Una respuesta, con su firma](Screenshots/Write.png)

![Las reglas de una cuenta](Screenshots/Rules.png)

---

## Las cuentas

El panel conoce los servidores de Gmail y de iCloud; para otros, elige *Other* y escribe los suyos.

Gmail e iCloud no aceptan aquí tu contraseña de siempre. Piden una *contraseña de aplicación*, que se crea en la página
de tu cuenta; las dos exigen para eso la verificación en dos pasos. Se ha usado con una cuenta real de Gmail; iCloud aún no se ha probado.

Outlook.com y las demás cuentas de Microsoft no funcionan: solo aceptan OAuth2, que Mail todavía no conoce.

---

## Direcciones

Escribe unas letras de un nombre o de una dirección en *To*, *Copy* o *Hidden Copy*, y debajo salen las personas que
encajan. Las flechas eligen, *Return* o *Tab* ponen la elegida y *Escape* quita la lista.

Las personas a las que escribes se añaden solas. La primera vez, Mail mira también para quién eran los últimos 500 mensajes
enviados de cada cuenta. Quienes te escriben no se añaden, porque cualquiera puede escribir: para eso está
*Message > Add Sender to Addresses*. En *Write > Addresses...* se añaden, se quitan y se les cambia el nombre, y eso se puede desactivar.

---

## Qué se guarda y dónde

El correo está en `~/Library/Mail`, que solo puedes leer tú: un índice, los mensajes leídos, los borradores y las direcciones. Las cuentas,
las firmas y las reglas están en las preferencias, `~/Library/Preferences/Mail.plist`.
**Nada de eso está cifrado.** La contraseña también se guarda ahí, en el archivo `Passwords`, solo si eliges
*Keep the password in this computer*; si no, se pide cada vez.

Con *Accounts > Master Password...* las contraseñas de tus cuentas se cifran (AES-256, y PBKDF2 para crear la clave).
Mail pide la contraseña maestra una vez, al abrirse. Si la olvidas, nadie puede averiguarla: *Forgotten...* borra las
contraseñas guardadas, y tu correo se queda. No cifra el correo, ni te protege de un programa que vigile lo que escribes
o la memoria de Mail mientras está abierto.

Si el certificado de un servidor no es bueno, Mail se detiene antes de decir tu contraseña y te explica por qué.

Los mensajes escritos como página los dibuja otro programa, que no recibe tus contraseñas. Con WebKitGTK en Linux (Debian), la
parte que lee la página está además encerrada con `bubblewrap`: no tiene red, pantalla ni teclado, y no ve tus documentos
ni tu correo. En FreeBSD, Qt WebEngine no está encerrado así: mantenlo actualizado.

---

## Requisitos

GNUstep, instalado con la [guía de NEXTSPACE](https://github.com/trunkmaster/nextspace), clang y estas bibliotecas:

```bash
# FreeBSD
sudo pkg install gmake pkgconf libetpan gnutls sqlite3 libX11 qt6-webengine
# Fedora
sudo dnf install libetpan-devel gnutls-devel sqlite-devel libX11-devel qt6-qtwebengine-devel
# Debian
sudo apt-get install libetpan-dev libgnutls28-dev libsqlite3-dev libx11-dev libwebkit2gtk-4.1-dev
```

Los mensajes escritos como una página los dibuja un programa aparte, `MailEngine`, porque ni GTK ni Qt pueden
compartir un proceso con AppKit. Se elige al compilar:

| Motor | `WEBENGINE=` | Se usa por defecto en |
|---|---|---|
| Qt WebEngine 6 (Chromium) | `qt` | FreeBSD, Fedora y los demás |
| WebKitGTK 4.1 | `webkit` | Debian, que no da correcciones de seguridad a Qt WebEngine |
| Ninguno: solo se ven las palabras | `none` | |

---

## Compilar

Desde la carpeta de las fuentes, en `sh`, `bash` o `zsh`. En GNU/Linux la orden es `make`; en FreeBSD, `gmake`:

```bash
. /Developer/Makefiles/GNUstep.sh
gmake
```

Con otro motor:

```bash
gmake WEBENGINE=webkit
```

Probarlo sin instalarlo:

```bash
openapp ./Mail.app
```

Instalarlo en `/Applications`, para todos los usuarios. `sudo` no conserva el entorno de GNUstep, así que se carga
otra vez. Si elegiste un motor, escribe aquí el mismo `WEBENGINE=`:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake install'
```

Quitarlo. Tu correo se queda en `~/Library/Mail`:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake uninstall'
```

---

## Límites conocidos

- Solo la bandeja de entrada se ve al momento; los demás buzones se miran al abrirlos, y *Check* mira el que está abierto.
- La búsqueda mira en el buzón abierto. Las palabras de dentro de los mensajes las busca el servidor: hace falta conexión, y
  cada uno lo hace a su manera. Gmail encuentra palabras enteras; otros, también trozos.
- Una conversación tiene los mensajes del buzón abierto y tus respuestas, que están en *Sent*. Lo que se hace con una que está
  cerrada se hace con todos sus mensajes, menos con tus respuestas. Mientras se busca algo, tus respuestas no se ven.
- Solo escribe texto sin formato.
- Las reglas solo actúan con Mail abierto; lo que llegó antes se ordena al abrirlo.
- Las imágenes de un dominio se ven según la dirección que dice el mensaje. Si tu servidor la marca como falsa
  (`dmarc=fail`), o está en el correo basura, no se ven; no todos los servidores la marcan.
- Las direcciones se quedan en este ordenador: no son las de Google ni las de iCloud.
- Los mensajes no se firman ni se cifran digitalmente.

---

## Estructura del proyecto

```
Mail/
├── ML*.h/m              — el correo: ventanas, cuentas, servidores, mensajes, borradores, reglas
├── Engine/engine-qt.cpp — lo que dibuja un mensaje, con Qt WebEngine
├── Engine/engine.c      — lo mismo, con WebKitGTK
├── English.lproj/       — las ventanas (.gorm)
├── Images/              — los iconos
├── Sounds/              — lo que se oye al llegar o enviar correo
├── Screenshots/         — las capturas de esta página
├── PB.project           — el proyecto, para Builder
```

El proyecto se mantiene con Builder y sus ventanas con Designer.

---

## Licencia

BSD de 2 cláusulas. Consulta `LICENSE`. Copyright © 2026 Andres Morales.

Las bibliotecas son del sistema y tienen licencias propias: libetpan (BSD), GnuTLS (LGPL), SQLite (dominio público),
Qt WebEngine y WebKitGTK (sobre todo LGPL).
