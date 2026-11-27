# proxmox-VM-Debian-mit-Odoo19
Debian mit Odoo19
# Odoo 19 in einer Proxmox-VM (Debian 13) – Installationsskript

Das Skript `odoo19-vm.sh` legt auf einem **Proxmox-Host** eine **virtuelle Maschine** (keine LXC-Container-Variante) mit dem offiziellen Debian-13-Cloud-Image an und installiert darin Odoo 19 aus dem Nightly-`.deb`. Optional kommen die OCA-Module für den DATEV-Export (`l10n-germany`, `server-ux`) dazu. Der QEMU Guest Agent wird ohne Nachfrage installiert.

Das Skript ist ein eigenes Hilfsskript. Es gehört nicht zum Projekt *community-scripts*. Für die Container-Variante gibt es das Skript `odoo19-lxc.sh` mit eigener README.

## Inhalt

1. [Voraussetzungen](#1-voraussetzungen)
2. [Skript bereitstellen und aufrufen](#2-skript-bereitstellen-und-aufrufen)
3. [Abfragen und Standardwerte](#3-abfragen-und-standardwerte)
4. [Was das Skript macht](#4-was-das-skript-macht)
5. [Nach der Installation](#5-nach-der-installation)
6. [Bekannte Einschränkungen](#6-bekannte-einschränkungen)
7. [Fehlersuche](#7-fehlersuche)
8. [Snapshot, Zurücksetzen, Löschen](#8-snapshot-zurücksetzen-löschen)
9. [Sicherheitshinweise](#9-sicherheitshinweise)

---

## 1. Voraussetzungen

- Proxmox VE, Ausführung als **root direkt auf dem Host**.
- Eine aktuelle Proxmox-VE-Version. Das Skript importiert die Disk mit der Option `import-from`; auf sehr alten Versionen schlägt dieser Schritt fehl.
- Internetzugang des Hosts und der späteren VM.
- Ein Storage für VM-Disks (Standard `local-lvm`) mit genug freiem Platz, plus ca. 0,5 GB für das Cloud-Image auf einem Verzeichnis-Storage (Standard `local`). Prüfen mit `pvesm status`; bei Thin-Pools zusätzlich `lvs -a` (Spalte `Data%`).
- Ein Storage mit aktiviertem Inhaltstyp **Snippets** (Standard `local`). Aktivieren im GUI: *Rechenzentrum → Storage → local → Bearbeiten → Inhalt → Snippets*. Fehlt er, bricht das Skript mit dieser Anleitung ab.
- Ein Terminal für die Abfragen. Ohne Terminal nutzt das Skript die Standardwerte.

## 2. Skript bereitstellen und aufrufen

### 2.1 Skript auf GitHub ablegen

1. Auf `https://github.com/new` ein **öffentliches** Repository anlegen, z. B. `proxmox-scripts`. Bei einem privaten Repository funktioniert der `curl`-Einzeiler ohne Token nicht.
2. **Add file → Upload files** wählen, `odoo19-vm.sh` hochladen und mit **Commit changes** bestätigen.
3. Spätere Änderungen direkt auf GitHub per Stift-Symbol einchecken. Die URL bleibt gleich.

### 2.2 Aufruf auf dem Proxmox-Host

```bash
bash -c "$(curl -fsSL [https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-vm.sh](https://github.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/tree/main/odoo19-vm.sh))"
```

URL vorher prüfen, ohne etwas auszuführen:

```bash
curl -fsSL https://github.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/tree/main/odoo19-vm.sh | head -n 5
```
https://github.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/tree/main
Ein 404 bedeutet: Benutzername, Repository-Name oder Branch stimmen nicht.

### 2.3 Aufruf mit vorbelegten Werten

Umgebungsvariablen erscheinen in den Abfragen als Standard. Beispiel mit fester IP:

```bash
VMID=201 IP=192.168.171.79/23 GW=192.168.170.1 DNS=192.168.170.1 \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-vm.sh)"
```

### 2.4 Aufruf ohne Abfragen

```bash
ASSUME_YES=yes VMID=201 \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-vm.sh)"
```

`ASSUME_YES=yes` überspringt alle Fragen und die Rückfrage am Ende. Es gelten die Standardwerte bzw. die gesetzten Umgebungsvariablen.

## 3. Abfragen und Standardwerte

**Enter übernimmt den Standard** in eckigen Klammern, z. B. `CPU-Kerne [2]:`.

| Variable | Standard | Bedeutung |
|---|---|---|
| `VMID` | nächste freie ID | VM-ID (Zahl ≥ 100) |
| `VM_NAME` | `odoo` | Name der VM |
| `CORES` | `2` | CPU-Kerne |
| `RAM` | `4096` | Arbeitsspeicher in MB |
| `DISK` | `20` | Festplatte in GB (mindestens 8) |
| `STORAGE` | `local-lvm` | Storage für die VM-Disk (verfügbare Storages werden aufgelistet) |
| `IMAGE_STORAGE` | `local` | Verzeichnis-Storage für das Cloud-Image |
| `SNIPPET_STORAGE` | `local` | Storage mit aktiviertem Inhaltstyp „Snippets“ |
| `BRIDGE` | `vmbr0` | Netzwerk-Bridge |
| `IP` | `dhcp` | `dhcp` oder statisch, z. B. `192.168.171.79/23` |
| `GW` | leer | Gateway, wird **nur bei statischer IP** abgefragt |
| `DNS` | `1.1.1.1` | Nameserver |
| `CI_USER` | `debian` | Benutzername in der VM (SSH-Login, `sudo`) |
| `EXTRA_SSH_KEY` | leer | Pfad zu einem zusätzlichen öffentlichen SSH-Key (optional) |
| `ODOO_VERSION` | `19.0` | Nightly-Zweig |
| `INSTALL_OCA` | `yes` | OCA-Repos `l10n-germany` und `server-ux` klonen |
| `OCA_BRANCH` | wie `ODOO_VERSION` | Branch der OCA-Repos, wird nur bei `INSTALL_OCA=yes` abgefragt |
| `PROXY_MODE` | `True` | Wert für `proxy_mode` (True bei Cloudflare-Tunnel / Reverse-Proxy) |
| `SNAPSHOT` | `yes` | Snapshot `odoo-fertig` am Ende anlegen |
| `ASSUME_YES` | `no` | `yes` überspringt alle Fragen; reine Umgebungsvariable, wird nicht abgefragt |
| `FORCE_DOWNLOAD` | `no` | `yes` lädt das Cloud-Image neu, auch wenn es schon vorhanden ist; reine Umgebungsvariable |

Eingaben werden geprüft: Zahlenfelder müssen Zahlen sein, `DISK` mindestens 8, `IP` muss `dhcp` oder `a.b.c.d/xx` sein, `PROXY_MODE` muss `True` oder `False` sein, bei statischer IP ist ein Gateway Pflicht, der Benutzername muss gültig sein. Ja/Nein-Fragen akzeptieren `yes`, `y`, `ja`, `j`, `no`, `n`, `nein`.

Nach den Abfragen zeigt das Skript eine Zusammenfassung und fragt einmal `Fortfahren? [j/N]`.

## 4. Was das Skript macht

### 4.1 Auf dem Proxmox-Host

1. **Vorprüfung:** läuft als root; `qm`, `pvesm`, `pvesh`, `ssh`, `ssh-keygen`, `curl`, `python3`, `openssl` vorhanden.
2. **Abfragen** und Prüfung der Eingaben (Abschnitt 3).
3. **Schutz vor Überschreiben:** Ist die ID bereits von einer VM oder einem Container belegt, bricht das Skript ab. **Es löscht nie eine vorhandene VM.** Eine alte VM muss bewusst von Hand entfernt werden (`qm stop <ID>; qm destroy <ID> --purge`, endgültig!).
4. **Cloud-Image:** Das Skript lädt `debian-13-generic-amd64.qcow2` aus `https://cloud.debian.org/images/cloud/trixie/latest/` in das ISO-Verzeichnis des `IMAGE_STORAGE`. Ein vorhandenes Image wird wiederverwendet (zum Aktualisieren löschen oder `FORCE_DOWNLOAD=yes`). Wird eine passende Prüfsumme (SHA512) gefunden, wird sie verglichen; sonst gibt es eine Warnung, und das Image wird über TLS ohne Prüfsummenvergleich verwendet.
5. **SSH-Schlüssel:** Das Skript erzeugt, falls nicht vorhanden, `/root/.ssh/odoo19_vm_ed25519`. Der öffentliche Teil (und ein optionaler `EXTRA_SSH_KEY`) kommt per Cloud-Init in die VM.
6. **Zufällige Passwörter** für den VM-Benutzer (Konsole, `sudo`) und das Odoo-Master-Passwort.
7. **Vendor-Snippet:** Eine Cloud-Init-Datei `odoo19-<VMID>-vendor.yaml` im Snippets-Storage installiert beim ersten Start `qemu-guest-agent` und aktiviert den Dienst.
8. **VM anlegen:** `qm create` mit VirtIO-Netzwerk und -SCSI, `--agent enabled=1`, serieller Konsole und `onboot=1`.
9. **Disk importieren** (`import-from`), auf die gewünschte Größe vergrößern, Cloud-Init-Laufwerk anhängen und Benutzer, Passwort, SSH-Key, IP, DNS und Vendor-Snippet setzen.
10. **Start** und Warten auf den Guest Agent (bis ca. 8 Minuten). Bei DHCP liest das Skript die IP über den Agent aus, bei statischer IP verwendet es die angegebene Adresse. Danach wartet es auf SSH.

### 4.2 In der VM

Das Skript erzeugt ein Installationsskript und führt es per `ssh ... sudo bash -s` in der VM aus.

1. **Auf Cloud-Init warten** (`cloud-init status --wait`), dann System aktualisieren. `apt` wartet bei gesperrter Paketverwaltung bis zu 300 s.
2. **Pakete:** `postgresql`, `git`, `curl`, `wget`, `equivs`, `python3-pypdf`, `python3-ldap`, `python3-chardet`, `qemu-guest-agent`.
3. **Dummy-Paket `python3-pypdf2`:** Das Odoo-19-.deb verlangt `python3-pypdf2`. Debian 13 liefert es nicht mehr, `apt install` scheitert sonst mit „not installable“. Ein leeres, mit `equivs` gebautes Paket erfüllt die Abhängigkeit. Odoo 19 nutzt `pypdf`; der `PyPDF2`-Import in `odoo/tools/pdf/__init__.py` steht in einem `try/except ImportError`.
4. **Odoo installieren:** `odoo_<Version>.latest_all.deb` von `nightly.odoo.com` laden und mit `apt` installieren. Die installierte Version steht danach in `/opt/Odoo_version.txt`.
5. **OCA-Repos** (wenn gewünscht) nach `/opt/odoo-addons/` klonen: `l10n-germany` (enthält `datev_export`, `datev_export_dtvf`, `datev_import_csv_dtvf`) und `server-ux` (enthält `date_range`, das `datev_export_dtvf` braucht). Scheitert ein Clone, etwa weil der Branch fehlt, warnt das Skript und macht ohne dieses Repo weiter.
6. **`/etc/odoo/odoo.conf`:** Alte Zeilen für `addons_path`, `proxy_mode` und `admin_passwd` werden entfernt und neu gesetzt.
7. **Dienst:** `systemctl enable` und `restart`, danach Warten auf Port 8069. Lauscht Odoo nicht, zeigt das Skript das Journal und bricht ab.

### 4.3 Abschluss

Optional Snapshot `odoo-fertig` anlegen und eine Zusammenfassung ausgeben: Odoo-URL, SSH-Befehl, Benutzer-Passwort und Odoo-Master-Passwort. **Die Passwörter werden nur einmal angezeigt und nicht gespeichert.**

## 5. Nach der Installation

1. **Datenbank anlegen:** `http://<IP>:8069` im Browser öffnen, Master-Passwort aus der Skriptausgabe eingeben, Datenbankname, E-Mail und Passwort festlegen, Land **Deutschland** wählen (lädt `l10n_de`).
2. **DATEV-Module installieren:** Entwicklermodus aktivieren, unter **Apps** die Liste aktualisieren, den Filter „Apps“ entfernen und nach `datev` suchen. Installationsreihenfolge:
   - `datev_export`
   - `datev_export_dtvf` (zieht `date_range` aus `server-ux` nach)
   - `datev_import_csv_dtvf`
3. **DATEV konfigurieren:** In den Einstellungen der Buchhaltung nach „DATEV“ suchen und die benötigten Werte eintragen. Wo genau die Menüs liegen, hängt vom Modul ab.
4. **Cloudflare-Tunnel** (falls genutzt): Im Ingress-Eintrag für den Hostnamen `http://<IP>:8069` eintragen, **ohne nginx** und ohne Port 80, das vermeidet Redirect-Loops. Das Skript setzt dafür `proxy_mode = True`. Danach den Tunnel bzw. das Add-on neu starten.
5. **SSH-Zugang:** `ssh -i /root/.ssh/odoo19_vm_ed25519 <CI_USER>@<IP>` (vom Proxmox-Host aus).

## 6. Bekannte Einschränkungen

- **Nightly-Build:** Das Odoo-.deb ist ein laufend wechselnder Stand. Zwei Läufe an verschiedenen Tagen liefern nicht dieselbe Version.
- **Debian-Image:** `latest` zeigt auf das jeweils aktuelle Image von Debian 13. Eine spätere Debian-Hauptversion wird nicht automatisch verwendet.
- **OCA-Branch:** Dass `19.0` in `l10n-germany` und `server-ux` existiert, wurde bei der manuellen Installation am 27.11.2026 festgestellt. Ob das später so bleibt, prüft das Skript beim Klonen selbst.
- **Prüfsumme:** Ob die Datei `SHA512SUMS` im Verzeichnis `latest` den Dateinamen so enthält, wurde nicht geprüft. Ohne passenden Eintrag gibt es nur eine Warnung.
- **Mailversand:** Nicht eingerichtet. Odoo versucht `localhost` als SMTP-Server und scheitert mit „Relay access denied“. Die DATEV-Tests stört das nicht. Für den Echtbetrieb unter *Einstellungen → Technisch → Ausgehende Mail-Server* einen SMTP-Server eintragen.
- **wkhtmltopdf:** Wird nicht installiert, PDF-Berichte (z. B. Rechnungen) können dadurch fehlen oder schlecht aussehen. Ob ein passendes Paket für Debian 13 verfügbar ist, wurde nicht geprüft.
- **Speicher:** Thin-Pools können überbucht sein (Warnung „Sum of all thin volume sizes exceeds the size of thin pool“). Das ist nur kritisch, wenn der Pool wirklich vollläuft.
- **Nicht getestet:** Das Skript wurde auf Syntax geprüft, aber nicht auf einem echten Proxmox-Host ausgeführt. Zuerst mit einer neuen VM-ID testen (z. B. 201).

## 7. Fehlersuche

| Symptom | Ursache / Maßnahme |
|---|---|
| `ID <ID> ist bereits vergeben` | Andere `VMID` wählen oder die alte VM bzw. den Container bewusst selbst löschen. |
| `Storage ... hat den Inhaltstyp 'Snippets' nicht aktiviert` | Im GUI unter *Rechenzentrum → Storage* den Inhaltstyp „Snippets“ aktivieren oder `SNIPPET_STORAGE` auf einen anderen Verzeichnis-Storage setzen. |
| Fehler bei `import-from` | Proxmox VE ist zu alt, oder der Ziel-Storage unterstützt den Import nicht. Anderen `STORAGE` wählen oder Proxmox aktualisieren. |
| `Guest Agent antwortet nicht` | Cloud-Init oder Netzwerk hängt. Konsole öffnen (`qm terminal <ID>`), in der VM `cloud-init status --long` und `/var/log/cloud-init-output.log` ansehen. Bei DHCP prüfen, ob die Bridge ein DHCP-Netz erreicht. |
| `SSH-Verbindung ... nicht möglich` | Prüfen, ob der Key `/root/.ssh/odoo19_vm_ed25519.pub` in der VM unter `~/.ssh/authorized_keys` des `CI_USER` steht. |
| `python3-pypdf2 ... not installable` bei manueller Installation | Debian 13 kennt das Paket nicht. Das Skript löst es mit dem Dummy-Paket (Abschnitt 4.2). |
| `wget`/`curl` meldet 404 für das Odoo-.deb | Dateiname im Browser unter `https://nightly.odoo.com/<Version>/nightly/deb/` nachsehen. |
| `Remote branch 19.0 not found` | Der OCA-Zweig existiert (noch) nicht. Das Skript überspringt das Repo und warnt. |
| Odoo startet nicht / Port 8069 leer | In der VM `journalctl -u odoo -n 50 --no-pager` und `tail -n 50 /var/log/odoo/odoo-server.log`. Nach dem Start ca. 10 s warten. |
| `datev_export_dtvf` lässt sich nicht installieren | Prüfen, ob `/opt/odoo-addons/server-ux` im `addons_path` steht und `date_range` dort liegt. Danach `systemctl restart odoo` und Apps-Liste aktualisieren. |
| Redirect-Loop über Cloudflare | Ingress muss `http://<IP>:8069` sein, kein nginx davor, `proxy_mode = True` gesetzt. |
| `qm: command not found` | Befehl nur auf dem Proxmox-Host ausführen, nicht in der VM. |
| Fehler „Mail-Zustellung fehlgeschlagen“ im Log | Siehe Abschnitt 6 (Mailversand). |

## 8. Snapshot, Zurücksetzen, Löschen

```bash
qm listsnapshot <ID>                 # Snapshots anzeigen
qm rollback <ID> odoo-fertig         # auf den Stand nach der Installation zurück
                                     # (alle späteren Änderungen gehen verloren)
qm delsnapshot <ID> odoo-fertig      # Snapshot löschen, wenn nicht mehr gebraucht
qm stop <ID>; qm destroy <ID> --purge   # VM ENDGÜLTIG löschen
```

Ein Snapshot wächst mit jeder Änderung in der VM. Bei knappem Thin-Pool sollte er nicht dauerhaft liegen bleiben. Zum Aufräumen gehört auch die Cloud-Init-Datei `odoo19-<ID>-vendor.yaml` im Snippets-Verzeichnis des Storages.

## 9. Sicherheitshinweise

- `curl | bash` führt alles, was in der Datei steht, als root auf dem Host aus. Nur Skripte aus einem Repository verwenden, das du selbst kontrollierst, und die Datei im Zweifel vorher lesen.
- Das Passwort des VM-Benutzers und das Odoo-Master-Passwort sind zufällig und werden nur einmal ausgegeben. Sofort notieren.
- Der Provisionierungs-Schlüssel `/root/.ssh/odoo19_vm_ed25519` ohne Passphrase bleibt auf dem Host und gibt Zugang zu jeder damit angelegten VM. Den Host entsprechend schützen. Nicht mehr benötigte VMs löschen.
- Das Master-Passwort steht in `/etc/odoo/odoo.conf` im Klartext, bis Odoo es in der Oberfläche durch einen Hash ersetzt. Den Hash nicht weitergeben.
- Odoo lauscht standardmäßig auf `0.0.0.0:8069`. Ohne Firewall ist es im lokalen Netz direkt erreichbar. Für den Zugriff von außen nur den Tunnel oder einen Reverse-Proxy verwenden.
