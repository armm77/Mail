# Mail

An electronic mail application for [NEXTSPACE](https://github.com/trunkmaster/nextspace), built on GNUstep, with the
look and the habits of the Mail of NeXT and what the mail of today needs.

> 🌐 [Versión en español](README.es.md)

---

## Features

- Several accounts in one window, by IMAP and SMTP, always with an encrypted connection
- Messages written as a page are seen as such, without programs inside and without asking for pictures to anybody
  until you say so, for one message, always for a domain or for all
- Write, reply, reply to all and forward, with attachments, drafts and a signature for each account
- An address book that completes who you write to, and fills itself with the people you have written to
- Mark, flag, delete and move the messages, one or many, also by dragging them to a mailbox; moves can be undone
- Empty the Trash, after asking
- Put in the Junk what is junk, and take back what is not
- Rules that put in order what arrives, by the sender, the receiver or the subject
- New mail is seen at once, if the server can tell it (IDLE), and every five minutes if it cannot
- The icon says how many messages are not read, and two sounds tell that mail arrived or was sent; they can be turned off
- What was read stays in the computer, and is seen again without a connection
- Before a link is opened in the browser, Mail says where it really goes and asks
- Look for messages by names, subjects and the words inside them; see all the headers or the source of a message
- Group the messages that answer one another (Mailbox, Group Conversations)

---

## Screenshots

![The mailboxes, the messages and the one that is read](Screenshots/Message.png)

![A reply, with its signature](Screenshots/Write.png)

![The rules of an account](Screenshots/Rules.png)

---

## Accounts

The panel knows the servers of Gmail and iCloud; for others, choose *Other* and write theirs.

Gmail and iCloud do not take your usual password here. They ask for an *app password*, that is made in the page of your
account; both need two-step verification for it. It has been used with a real account of Gmail; iCloud has not been tried yet.

Outlook.com and the other accounts of Microsoft do not work: they only take OAuth2, that Mail does not know yet.

---

## Addresses

Write some letters of a name or an address in *To*, *Copy* or *Hidden Copy*, and the people that fit come out below. The
arrows choose, *Return* or *Tab* put the one that is chosen, and *Escape* takes the list away.

The people you write to are added by themselves. The first time, Mail also looks at who the last 500 messages that each
account sent were for. Those who write to you are not added, because anybody can write: for that there is
*Message > Add Sender to Addresses*. In *Write > Addresses...* they are added, removed and renamed, and that can be turned off.

---

## What is kept, and where

The mail is in `~/Library/Mail`, that only you can read: an index, the messages that were read, the drafts and the addresses. The accounts,
the signatures and the rules are in the preferences, `~/Library/Preferences/Mail.plist`.
**None of that is encrypted.** The password is kept there too, in the file `Passwords`, only if you choose
*Keep the password in this computer*; if not, it is asked for each time.

With *Accounts > Master Password...* the passwords of your accounts are encrypted (AES-256, and PBKDF2 to make the key).
Mail asks for the master password once, when it opens. If you forget it nobody can find it out: *Forgotten...* deletes the
passwords that were kept, and your mail stays. It does not encrypt the mail, and it does not protect you from a program
that watches what you type or the memory of Mail while it is open.

If the certificate of a server is not good, Mail stops before it says your password, and tells you why.

The messages written as a page are drawn by another program, that is not told your passwords. With WebKitGTK in Linux (Debian)
what reads the page is also shut in with `bubblewrap`: it has no network, screen or keyboard, and it does not see your
documents or your mail. Qt WebEngine is not shut in like that in FreeBSD: keep it up to date.

---

## Requirements

GNUstep, installed with the [NEXTSPACE build guide](https://github.com/trunkmaster/nextspace), clang, and these libraries:

```bash
# FreeBSD
sudo pkg install gmake pkgconf libetpan gnutls sqlite3 libX11 qt6-webengine
# Fedora
sudo dnf install libetpan-devel gnutls-devel sqlite-devel libX11-devel qt6-qtwebengine-devel
# Debian
sudo apt-get install libetpan-dev libgnutls28-dev libsqlite3-dev libx11-dev libwebkit2gtk-4.1-dev
```

The messages written as a page are drawn by a program apart, `MailEngine`, because neither GTK nor Qt can share a
process with AppKit. It is chosen when building:

| Engine | `WEBENGINE=` | Used by default in |
|---|---|---|
| Qt WebEngine 6 (Chromium) | `qt` | FreeBSD, Fedora and the others |
| WebKitGTK 4.1 | `webkit` | Debian, that gives no security fixes to Qt WebEngine |
| None: only the words are seen | `none` | |

---

## Building

From the folder of the sources, in `sh`, `bash` or `zsh`. In GNU/Linux the command is `make`; in FreeBSD, `gmake`:

```bash
. /Developer/Makefiles/GNUstep.sh
gmake
```

With another engine:

```bash
gmake WEBENGINE=webkit
```

Try it without installing it:

```bash
openapp ./Mail.app
```

Install it in `/Applications`, for all users. `sudo` does not keep the environment of GNUstep, so it is loaded
again. If you chose an engine, write the same `WEBENGINE=` here:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake install'
```

Remove it. Your mail stays in `~/Library/Mail`:

```bash
sudo sh -c '. /Developer/Makefiles/GNUstep.sh && gmake uninstall'
```

---

## Known limits

- Only the inbox is seen at once; the other mailboxes are looked at when you open them, and *Check* looks at the one that is open.
- The search looks in the mailbox that is open. The words inside the messages are looked for by the server, so that needs a
  connection, and each server has its way: Gmail finds whole words, others also pieces of them.
- A conversation has the messages of the mailbox that is open and your answers, that are in Sent. What is done to one that is
  closed is done to all its messages, except to your answers. While something is looked for, your answers are not seen.
- It writes plain text only.
- The rules work only while Mail is open; what arrived before is put in order when it opens.
- The pictures of a domain are shown by the address that the message says. If your server marks it as false
  (`dmarc=fail`), or it is in the junk, they are not; not all the servers mark it.
- The addresses stay in this computer: they are not those of Google or iCloud.
- Messages are neither signed nor encrypted.

---

## Project structure

```
Mail/
├── ML*.h/m              — the mail: windows, accounts, servers, messages, drafts, rules
├── Engine/engine-qt.cpp — what draws a message, with Qt WebEngine
├── Engine/engine.c      — the same, with WebKitGTK
├── English.lproj/       — the windows (.gorm)
├── Images/              — the icons
├── Sounds/              — what is heard when mail arrives or is sent
├── Screenshots/         — the pictures of this page
├── PB.project           — the project, for Builder
```

The project is kept with Builder and its windows with Designer.

---

## License

BSD 2-Clause. See `LICENSE`. Copyright © 2026 Andres Morales.

The libraries belong to the system and have licenses of their own: libetpan (BSD), GnuTLS (LGPL), SQLite (public
domain), Qt WebEngine and WebKitGTK (mostly LGPL).
