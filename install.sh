#!/bin/bash
# ==============================================================================
# Saale Kinetik Media - VideoWall Suite 1-Click Installer
# Lädt das signierte, Nuitka-geschützte Kunden-Release von GitHub Releases,
# installiert alle Abhängigkeiten und startet den Einrichtungs-Assistenten.
# ==============================================================================
set -e

REPO="Saale-Kinetik-Media/videowall-releases"
TAG="latest"
WORK_DIR="/tmp/skm-videowall-install"

while [ $# -gt 0 ]; do
    case "$1" in
        --tag) TAG="$2"; shift 2 ;;
        -h|--help)
            echo "Verwendung: curl -fsSL https://downloads.saale-kinetik-media.de/videowall/install.sh | sudo bash"
            echo "Optional:   bash install.sh --tag v1.3.0"
            exit 0
            ;;
        *) shift ;;
    esac
done

echo "======================================================================"
echo "  SAALE KINETIK MEDIA - VIDEOWALL SUITE INSTALLER"
echo "  Release-Quelle: ${REPO} (${TAG})"
echo "======================================================================"

if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
else
    SUDO="sudo"
    if ! sudo -n true 2>/dev/null; then
        if [ -r /dev/tty ]; then
            echo "Hinweis: Root-Rechte erforderlich – bitte Passwort für sudo eingeben:"
            sudo -v < /dev/tty
        else
            echo "[FEHLER] Bitte mit Root-Rechten ausführen:" >&2
            echo "  curl -fsSL https://downloads.saale-kinetik-media.de/videowall/install.sh | sudo bash" >&2
            exit 1
        fi
    fi
fi

echo "[1/4] Prüfe Basis-Werkzeuge (curl, tar, python3)..."
MISSING_PKGS=""
command -v curl >/dev/null 2>&1 || MISSING_PKGS="$MISSING_PKGS curl"
command -v tar >/dev/null 2>&1 || MISSING_PKGS="$MISSING_PKGS tar"
command -v python3 >/dev/null 2>&1 || MISSING_PKGS="$MISSING_PKGS python3"
if [ -n "$MISSING_PKGS" ]; then
    $SUDO apt-get update -qq
    $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $MISSING_PKGS ca-certificates
fi

if [ "$TAG" = "latest" ]; then
    API_URL="https://api.github.com/repos/${REPO}/releases/latest"
else
    API_URL="https://api.github.com/repos/${REPO}/releases/tags/${TAG}"
fi

echo "[2/4] Frage aktuelles Release ab..."
RESP=$(curl -sS -w "\n%{http_code}" -H "Accept: application/vnd.github+json" "$API_URL")
HTTP_CODE=$(echo "$RESP" | tail -n1)
BODY=$(echo "$RESP" | sed '$d')

if [ "$HTTP_CODE" != "200" ]; then
    echo "[FEHLER] Release-Abfrage fehlgeschlagen (HTTP ${HTTP_CODE})." >&2
    exit 1
fi

ARCH=$(uname -m)
PYTAG=$(python3 -c "import sys; print(f'py{sys.version_info.major}{sys.version_info.minor}')")
echo "       Erkannte Plattform: Linux ${ARCH} (${PYTAG})"

ASSET_INFO=$(BODY="$BODY" ARCH="$ARCH" PYTAG="$PYTAG" python3 - << 'PYEOF'
import json, os, sys
data = json.loads(os.environ["BODY"])
arch = os.environ["ARCH"]
pytag = os.environ["PYTAG"]
assets = data.get("assets") or []

suffix = f"-protected-linux-{arch}-{pytag}.tar.gz"
tar_asset = next((a for a in assets if a.get("name", "").endswith(suffix)), None)
sha_asset = None
if tar_asset:
    sha_name = tar_asset["name"] + ".sha256"
    sha_asset = next((a for a in assets if a.get("name") == sha_name), None)

tag_name = data.get("tag_name", "unknown")
if tar_asset:
    print(f"OK|{tag_name}|{tar_asset['browser_download_url']}|{tar_asset['name']}|{sha_asset['browser_download_url'] if sha_asset else ''}")
else:
    avail = ", ".join(a.get("name", "") for a in assets if a.get("name", "").endswith(".tar.gz")) or "keine"
    print(f"MISSING|{tag_name}||{avail}|")
PYEOF
)

IFS='|' read -r STATUS REL_TAG DL_URL FILE_NAME SHA_URL <<< "$ASSET_INFO"

if [ "$STATUS" != "OK" ]; then
    echo "[FEHLER] Für Linux ${ARCH} (${PYTAG}) ist in Release ${REL_TAG} kein passendes Binärpaket hinterlegt." >&2
    echo "         Verfügbare Pakete: ${FILE_NAME}" >&2
    echo "         Support: Kontakt@Saale-Kinetik-media.de" >&2
    exit 1
fi

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/extract"

echo "[3/4] Lade VideoWall Suite ${REL_TAG} (${FILE_NAME}) herunter..."
curl -fL --progress-bar -o "${WORK_DIR}/${FILE_NAME}" "$DL_URL"

if [ -n "$SHA_URL" ]; then
    curl -fsSL -o "${WORK_DIR}/${FILE_NAME}.sha256" "$SHA_URL"
    EXPECTED_SHA=$(awk '{print $1}' "${WORK_DIR}/${FILE_NAME}.sha256")
    ACTUAL_SHA=$(sha256sum "${WORK_DIR}/${FILE_NAME}" | awk '{print $1}')
    if [ -n "$EXPECTED_SHA" ] && [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
        echo "[FEHLER] SHA-256 Prüfsumme stimmt nicht überein! Abbruch." >&2
        rm -rf "$WORK_DIR"
        exit 1
    fi
    echo "       SHA-256 Prüfsumme erfolgreich verifiziert."
fi

echo "[4/4] Entpacke Paket & starte schlüsselfertige Appliance-Installation..."
tar -xzf "${WORK_DIR}/${FILE_NAME}" -C "${WORK_DIR}/extract"

INSTALLER_PATH=$(find "${WORK_DIR}/extract" -maxdepth 4 -type f -name "install_appliance.sh" | head -n1)
if [ -z "$INSTALLER_PATH" ]; then
    echo "[FEHLER] install_appliance.sh wurde im Release-Archiv nicht gefunden." >&2
    rm -rf "$WORK_DIR"
    exit 1
fi

chmod +x "$INSTALLER_PATH"
$SUDO bash "$INSTALLER_PATH"

rm -rf "$WORK_DIR"

if [ -x /opt/openvideowall/scripts/show-ip-banner.sh ]; then
    bash /opt/openvideowall/scripts/show-ip-banner.sh
fi
