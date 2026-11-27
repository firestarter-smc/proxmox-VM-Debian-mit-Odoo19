#!/usr/bin/env bash
# =============================================================================
# odoo19-vm.sh - Odoo 19 (Nightly-.deb) + OCA DATEV in einer Proxmox-VM
#                mit dem aktuellen Debian-Stable-Cloud-Image (Debian 13 "trixie")
# Aufruf auf dem Proxmox-HOST als root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/odoo19-vm.sh)"
# Das Skript fragt alle Einstellungen ab; Enter uebernimmt den Standard in [ ].
# Standardwerte per Umgebungsvariable vorbelegbar, z.B.:
#   VMID=201 IP=192.168.171.79/23 GW=192.168.170.1 bash -c "$(curl -fsSL ...)"
# Ohne Abfrage (nur Standardwerte bzw. Umgebungsvariablen): ASSUME_YES=yes
# Das Skript loescht NIEMALS eine vorhandene VM.
# =============================================================================
set -Eeuo pipefail

# ---------- Hilfsfunktionen ----------
msg()  { echo -e "\e[1;34m[INFO]\e[0m $*"; }
ok()   { echo -e "\e[1;32m[ OK ]\e[0m $*"; }
warn() { echo -e "\e[1;33m[WARN]\e[0m $*"; }
die()  { echo -e "\e[1;31m[FEHLER]\e[0m $*" >&2; exit 1; }
trap 'die "Abbruch in Zeile $LINENO (Befehl: $BASH_COMMAND). Die VM bleibt zur Analyse bestehen."' ERR

# ---------- Mindestpruefung ----------
[[ $EUID -eq 0 ]] || die "Bitte als root auf dem Proxmox-Host ausfuehren."
for c in qm pvesm pvesh ssh ssh-keygen curl python3 openssl; do
  command -v "$c" >/dev/null || die "'$c' nicht gefunden - das Skript gehoert auf den Proxmox-HOST."
done

# ---------- Interaktive Abfrage ----------
ASSUME_YES="${ASSUME_YES:-no}"
INTERACTIVE=yes
[[ "$ASSUME_YES" == "yes" ]] && INTERACTIVE=no
[[ -r /dev/tty ]] || INTERACTIVE=no

ask() {  # ask VARIABLE "Frage" "Standard"
  local var="$1" prompt="$2" def="$3" reply=""
  if [[ "$INTERACTIVE" == "yes" ]]; then
    read -r -p "$(echo -e "\e[1m${prompt}\e[0m [${def:-leer}]: ")" reply </dev/tty || reply=""
  fi
  printf -v "$var" '%s' "${reply:-$def}"
}
ask_yn() {  # ask_yn VARIABLE "Frage" "yes|no"
  local yn_var="$1" yn_prompt="$2" yn_def="$3" yn_val=""
  while true; do
    ask yn_val "$yn_prompt (yes/no)" "$yn_def"
    case "${yn_val,,}" in
      y|yes|j|ja) printf -v "$yn_var" '%s' yes; return;;
      n|no|nein)  printf -v "$yn_var" '%s' no;  return;;
      *) [[ "$INTERACTIVE" == "yes" ]] || die "Ungueltiger Wert fuer $yn_var: '$yn_val'"
         warn "Bitte yes oder no eingeben.";;
    esac
  done
}

[[ "$INTERACTIVE" == "yes" ]] && echo -e "\n--- Einstellungen: Enter uebernimmt den Standard ---\n"

ask VMID             "VM-ID"                                 "${VMID:-$(pvesh get /cluster/nextid)}"
ask VM_NAME          "VM-Name"                               "${VM_NAME:-odoo}"
ask CORES            "CPU-Kerne"                             "${CORES:-2}"
ask RAM              "RAM in MB"                             "${RAM:-4096}"
ask DISK             "Festplatte in GB (mind. 8)"            "${DISK:-20}"
if [[ "$INTERACTIVE" == "yes" ]]; then
  echo "Verfuegbare Storages fuer VM-Disks:"
  pvesm status --content images | awk 'NR>1{printf "  %s (%s, %s belegt)\n",$1,$2,$NF}'
fi
ask STORAGE          "Storage fuer die VM-Disk"              "${STORAGE:-local-lvm}"
ask IMAGE_STORAGE    "Storage fuer das Cloud-Image (Verzeichnis-Typ)" "${IMAGE_STORAGE:-local}"
ask SNIPPET_STORAGE  "Storage mit aktiviertem Inhaltstyp 'Snippets'"  "${SNIPPET_STORAGE:-local}"
ask BRIDGE           "Netzwerk-Bridge"                       "${BRIDGE:-vmbr0}"
ask IP               "IP (dhcp oder z.B. 192.168.171.79/23)" "${IP:-dhcp}"
if [[ "$IP" == "dhcp" ]]; then
  GW=""
else
  ask GW             "Gateway"                               "${GW:-}"
fi
ask DNS              "DNS-Server"                            "${DNS:-1.1.1.1}"
ask CI_USER          "Benutzername in der VM (mit sudo)"     "${CI_USER:-debian}"
ask EXTRA_SSH_KEY    "Pfad zu einem zusaetzlichen oeffentlichen SSH-Key (optional)" "${EXTRA_SSH_KEY:-}"
ask ODOO_VERSION     "Odoo-Version (Nightly-Zweig)"          "${ODOO_VERSION:-19.0}"
ask_yn INSTALL_OCA   "OCA-Repos l10n-germany + server-ux klonen" "${INSTALL_OCA:-yes}"
if [[ "$INSTALL_OCA" == "yes" ]]; then
  ask OCA_BRANCH     "Branch der OCA-Repos"                  "${OCA_BRANCH:-$ODOO_VERSION}"
else
  OCA_BRANCH="${OCA_BRANCH:-$ODOO_VERSION}"
fi
ask PROXY_MODE       "proxy_mode (True/False; True bei Cloudflare-Tunnel)" "${PROXY_MODE:-True}"
ask_yn SNAPSHOT      "Snapshot 'odoo-fertig' am Ende anlegen" "${SNAPSHOT:-yes}"

# ---------- Eingaben pruefen ----------
[[ "$VMID" =~ ^[0-9]+$ && "$VMID" -ge 100 ]] || die "VMID muss eine Zahl >= 100 sein."
for v in CORES RAM DISK; do
  [[ "${!v}" =~ ^[0-9]+$ ]] || die "$v muss eine Zahl sein (aktuell: '${!v}')."
done
[[ "$DISK" -ge 8 ]] || die "DISK muss mindestens 8 GB betragen (das Cloud-Image ist bereits mehrere GB gross)."
[[ "$PROXY_MODE" =~ ^(True|False)$ ]] || die "PROXY_MODE muss True oder False sein."
[[ "$IP" == "dhcp" || "$IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]] \
  || die "IP muss 'dhcp' oder im Format a.b.c.d/xx angegeben sein."
[[ "$CI_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Ungueltiger Benutzername: '$CI_USER'"

# ---------- Vorpruefungen ----------
if qm status "$VMID" &>/dev/null || pct status "$VMID" &>/dev/null; then
  die "ID $VMID ist bereits vergeben (VM oder Container). Andere ID waehlen oder bewusst selbst loeschen."
fi
if [[ "$IP" != "dhcp" && -z "$GW" ]]; then
  die "Bei statischer IP muss ein Gateway angegeben werden (z.B. 192.168.170.1)."
fi
pvesm status --content images   | awk 'NR>1{print $1}' | grep -qx "$STORAGE" \
  || die "Storage '$STORAGE' nicht gefunden oder fuer VM-Disks (images) nicht freigegeben."
pvesm status --content snippets | awk 'NR>1{print $1}' | grep -qx "$SNIPPET_STORAGE" \
  || die "Storage '$SNIPPET_STORAGE' hat den Inhaltstyp 'Snippets' nicht aktiviert. Im Proxmox-GUI: Rechenzentrum -> Storage -> $SNIPPET_STORAGE -> Bearbeiten -> Inhalt -> 'Snippets' aktivieren."
if [[ -n "$EXTRA_SSH_KEY" && ! -r "$EXTRA_SSH_KEY" ]]; then
  die "Zusaetzlicher SSH-Key '$EXTRA_SSH_KEY' nicht lesbar."
fi

cat <<EOT

  Es wird angelegt:
    VM-ID .......... $VMID ($VM_NAME)  - Debian 13 (trixie) Cloud-Image
    Ressourcen ..... $CORES Kerne, $RAM MB RAM, $DISK GB auf $STORAGE
    Netzwerk ....... $BRIDGE, IP=$IP, GW=${GW:-automatisch}, DNS=$DNS
    Benutzer ....... $CI_USER (SSH-Key-Login, zufaelliges Passwort fuer die Konsole)
    Odoo ........... $ODOO_VERSION (Nightly), OCA-Module: $INSTALL_OCA (Branch $OCA_BRANCH)
    proxy_mode ..... $PROXY_MODE      Snapshot: $SNAPSHOT

EOT
if [[ "$ASSUME_YES" != "yes" ]]; then
  read -r -p "Fortfahren? [j/N] " ANSWER </dev/tty
  [[ "$ANSWER" =~ ^[jJyY]$ ]] || die "Abgebrochen."
fi

# ---------- Cloud-Image ----------
IMG_NAME="debian-13-generic-amd64.qcow2"
IMG_URL="https://cloud.debian.org/images/cloud/trixie/latest/${IMG_NAME}"
IMG_DIR="$(dirname "$(pvesm path "${IMAGE_STORAGE}:iso/dummy.iso")")"
mkdir -p "$IMG_DIR"
IMG="${IMG_DIR}/${IMG_NAME}"
if [[ -s "$IMG" && "${FORCE_DOWNLOAD:-no}" != "yes" ]]; then
  msg "Vorhandenes Image wird wiederverwendet: $IMG (zum Aktualisieren Datei loeschen oder FORCE_DOWNLOAD=yes)"
else
  msg "Lade Debian-13-Cloud-Image herunter"
  curl -fL --proto '=https' -o "${IMG}.part" "$IMG_URL"
  SUMS="$(curl -fsSL --proto '=https' "$(dirname "$IMG_URL")/SHA512SUMS" 2>/dev/null || true)"
  EXPECTED="$(awk -v f="$IMG_NAME" '$2==f || $2=="*"f {print $1}' <<<"$SUMS" | head -n1)"
  if [[ -n "$EXPECTED" ]]; then
    ACTUAL="$(sha512sum "${IMG}.part" | awk '{print $1}')"
    [[ "$EXPECTED" == "$ACTUAL" ]] || { rm -f "${IMG}.part"; die "Pruefsumme des Images stimmt nicht."; }
    ok "Pruefsumme (SHA512) stimmt"
  else
    warn "Keine passende Pruefsumme gefunden - Image wird ohne Pruefsummenvergleich verwendet (Download per TLS von cloud.debian.org)."
  fi
  mv "${IMG}.part" "$IMG"
fi

# ---------- SSH-Schluessel und Zugangsdaten ----------
KEY="/root/.ssh/odoo19_vm_ed25519"
mkdir -p /root/.ssh && chmod 700 /root/.ssh
[[ -f "$KEY" ]] || ssh-keygen -q -t ed25519 -N "" -C "odoo19-vm-provisioning" -f "$KEY"
SSHKEYS_FILE="$(mktemp)"
cat "${KEY}.pub" > "$SSHKEYS_FILE"
[[ -n "$EXTRA_SSH_KEY" ]] && cat "$EXTRA_SSH_KEY" >> "$SSHKEYS_FILE"

USER_PW="$(openssl rand -base64 18)"
ODOO_MASTER_PW="$(openssl rand -base64 18 | tr -d '/+=')"

# ---------- Vendor-Snippet: Guest Agent beim ersten Start installieren ----------
SNIP_FILE="odoo19-${VMID}-vendor.yaml"
SNIP_PATH="$(pvesm path "${SNIPPET_STORAGE}:snippets/${SNIP_FILE}")"
mkdir -p "$(dirname "$SNIP_PATH")"
cat > "$SNIP_PATH" <<'EOF'
#cloud-config
package_update: true
packages:
  - qemu-guest-agent
runcmd:
  - systemctl enable --now qemu-guest-agent
EOF

# ---------- VM anlegen ----------
msg "Lege VM $VMID an"
qm create "$VMID" --name "$VM_NAME" \
  --memory "$RAM" --balloon 0 --cores "$CORES" --cpu host \
  --net0 "virtio,bridge=${BRIDGE}" \
  --scsihw virtio-scsi-pci --ostype l26 \
  --agent enabled=1 --serial0 socket --onboot 1 >/dev/null

msg "Importiere Cloud-Image als Disk"
qm set "$VMID" --scsi0 "${STORAGE}:0,import-from=${IMG},discard=on,ssd=1" >/dev/null
qm resize "$VMID" scsi0 "${DISK}G" >/dev/null

IPCONFIG="ip=dhcp"
[[ "$IP" != "dhcp" ]] && IPCONFIG="ip=${IP},gw=${GW}"

qm set "$VMID" --ide2 "${STORAGE}:cloudinit" --boot order=scsi0 \
  --ciuser "$CI_USER" --cipassword "$USER_PW" \
  --sshkeys "$SSHKEYS_FILE" \
  --ipconfig0 "$IPCONFIG" --nameserver "$DNS" \
  --cicustom "vendor=${SNIPPET_STORAGE}:snippets/${SNIP_FILE}" >/dev/null
rm -f "$SSHKEYS_FILE"

msg "Starte VM"
qm start "$VMID"

# ---------- Auf Guest Agent und IP warten ----------
msg "Warte auf den Guest Agent (Erststart, Cloud-Init, Paketinstallation; bis ca. 8 Minuten)"
AGENT_UP=no
for i in $(seq 1 96); do
  if qm agent "$VMID" ping &>/dev/null; then AGENT_UP=yes; break; fi
  sleep 5
done
[[ "$AGENT_UP" == "yes" ]] || die "Guest Agent antwortet nicht. Konsole der VM pruefen (qm terminal $VMID) und /var/log/cloud-init-output.log lesen."
ok "Guest Agent laeuft"

if [[ "$IP" == "dhcp" ]]; then
  VM_IP=""
  for i in $(seq 1 24); do
    VM_IP="$(qm guest cmd "$VMID" network-get-interfaces 2>/dev/null | python3 -c '
import sys, json
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit()
for i in data:
    if i.get("name") == "lo":
        continue
    for a in i.get("ip-addresses", []):
        if a.get("ip-address-type") == "ipv4":
            print(a["ip-address"]); sys.exit()
' || true)"
    [[ -n "$VM_IP" ]] && break
    sleep 5
  done
  [[ -n "$VM_IP" ]] || die "Keine IPv4-Adresse der VM ermittelt."
else
  VM_IP="${IP%/*}"
fi
ok "VM-IP: $VM_IP"

SSH_OPTS=(-i "$KEY" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o LogLevel=ERROR)
msg "Warte auf SSH"
for i in $(seq 1 30); do
  ssh "${SSH_OPTS[@]}" "${CI_USER}@${VM_IP}" true 2>/dev/null && break
  sleep 4
  [[ $i -eq 30 ]] && die "SSH-Verbindung zu ${CI_USER}@${VM_IP} nicht moeglich."
done
ok "SSH verbunden"

# ---------- Installationsskript fuer die VM erzeugen ----------
INNER="$(mktemp)"
{
  printf 'ODOO_VERSION=%q\nINSTALL_OCA=%q\nOCA_BRANCH=%q\nPROXY_MODE=%q\nODOO_MASTER_PW=%q\n' \
    "$ODOO_VERSION" "$INSTALL_OCA" "$OCA_BRANCH" "$PROXY_MODE" "$ODOO_MASTER_PW"
  cat <<'INNER_EOF'
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 LANG=C.UTF-8
APT="apt-get -o DPkg::Lock::Timeout=300 -y -qq"

echo ">> Warte auf Abschluss von Cloud-Init"
cloud-init status --wait >/dev/null 2>&1 || true

echo ">> System aktualisieren"
$APT update
$APT upgrade

echo ">> Basispakete"
$APT install ca-certificates curl wget git locales postgresql equivs \
  python3-pypdf python3-ldap python3-chardet qemu-guest-agent

# Debian 13 hat python3-pypdf2 nicht mehr, das Odoo-.deb verlangt es aber.
# Odoo 19 nutzt pypdf, daher reicht ein leeres Paket, das die Abhaengigkeit erfuellt.
echo ">> Dummy-Paket python3-pypdf2"
cd /tmp
cat > pypdf2-dummy <<'EOF'
Section: misc
Priority: optional
Standards-Version: 3.9.2
Package: python3-pypdf2
Version: 99.0
Depends: python3-pypdf
Description: Dummy, provided by python3-pypdf
EOF
equivs-build pypdf2-dummy >/dev/null
$APT install ./python3-pypdf2_99.0_all.deb

echo ">> Odoo ${ODOO_VERSION} herunterladen und installieren"
curl -fL --proto '=https' "https://nightly.odoo.com/${ODOO_VERSION}/nightly/deb/odoo_${ODOO_VERSION}.latest_all.deb" -o /tmp/odoo.deb
$APT install /tmp/odoo.deb
rm -f /tmp/odoo.deb
dpkg-query -W -f='${Version}\n' odoo > /opt/Odoo_version.txt

ADDONS="/usr/lib/python3/dist-packages/odoo/addons,/usr/lib/python3/dist-packages/addons"
if [[ "$INSTALL_OCA" == "yes" ]]; then
  echo ">> OCA-Repositories (Branch ${OCA_BRANCH})"
  mkdir -p /opt/odoo-addons
  for repo in l10n-germany server-ux; do
    if git clone --depth 1 -b "$OCA_BRANCH" "https://github.com/OCA/${repo}.git" "/opt/odoo-addons/${repo}"; then
      ADDONS="${ADDONS},/opt/odoo-addons/${repo}"
    else
      echo "WARNUNG: ${repo} (Branch ${OCA_BRANCH}) konnte nicht geklont werden - uebersprungen"
    fi
  done
  chown -R odoo:odoo /opt/odoo-addons
fi

echo ">> /etc/odoo/odoo.conf anpassen"
CONF=/etc/odoo/odoo.conf
sed -i -E '/^;?\s*(addons_path|proxy_mode|admin_passwd)\s*=/d' "$CONF"
cat >> "$CONF" <<EOF
admin_passwd = ${ODOO_MASTER_PW}
addons_path = ${ADDONS}
proxy_mode = ${PROXY_MODE}
EOF

systemctl enable odoo >/dev/null 2>&1
systemctl restart odoo
for i in $(seq 1 30); do ss -tln | grep -q ':8069 ' && break; sleep 2; done
ss -tln | grep -q ':8069 ' || { echo "Odoo lauscht nicht auf 8069"; journalctl -u odoo -n 30 --no-pager; exit 1; }
echo ">> Odoo laeuft auf Port 8069"
INNER_EOF
} > "$INNER"

msg "Installiere Odoo in der VM (dauert einige Minuten)"
ssh "${SSH_OPTS[@]}" "${CI_USER}@${VM_IP}" "sudo bash -s" < "$INNER"
rm -f "$INNER"

# ---------- Abschluss ----------
if [[ "$SNAPSHOT" == "yes" ]]; then
  msg "Erzeuge Snapshot 'odoo-fertig'"
  qm snapshot "$VMID" odoo-fertig || warn "Snapshot fehlgeschlagen (Speicherplatz?)"
fi
trap - ERR

cat <<EOT

==================== FERTIG ====================
 Odoo URL .............. http://${VM_IP}:8069
 VM .................... ${VMID} (${VM_NAME}), Debian 13
 SSH ................... ssh -i ${KEY} ${CI_USER}@${VM_IP}
 Benutzer-Passwort ..... ${USER_PW}   (Konsole / sudo)
 Odoo Master-Passwort .. ${ODOO_MASTER_PW}

 Cloudflared-Ingress: http://${VM_IP}:8069 (kein nginx, kein Port 80)
 Danach im Browser Datenbank anlegen, Entwicklermodus,
 Apps-Liste aktualisieren, 'datev' suchen.
 Passwoerter jetzt notieren - sie werden nicht gespeichert.
================================================
EOT
