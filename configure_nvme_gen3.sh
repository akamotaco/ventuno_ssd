#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTION="${1:---enable}"

usage() {
  cat << EOF
Usage: sudo $0 [--enable | --disable | --status]

  --enable   Install and enable nvme-pcie-gen3.service, switch the NVMe PCIe
             root port to Gen 3 (8.0 GT/s) immediately, and verify AER counters.
  --disable  Disable and remove nvme-pcie-gen3.service (restores default link
             speed on next reboot).
  --status   Show current NVMe PCIe link speed, AER counters, and service state.
EOF
}

resolve_root_port() {
  local rp_path rp_bdf
  if [[ -e /sys/class/nvme/nvme0/device ]]; then
    rp_path=$(readlink -f /sys/class/nvme/nvme0/device/.. 2>/dev/null || true)
    rp_bdf=$(basename "$rp_path")
    if [[ "$rp_bdf" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]]; then
      echo "$rp_bdf"
      return 0
    fi
  fi
  echo "0001:00:00.0"
}

read_aer() {
  local aer_file="$1" key="$2"
  if [[ -r "$aer_file" ]]; then
    awk -v k="$key" '$1 == k { print $2 }' "$aer_file"
  else
    echo "0"
  fi
}

RP_BDF=$(resolve_root_port)
RP_SYS="/sys/bus/pci/devices/${RP_BDF}"
AER_FILE="${RP_SYS}/aer_dev_correctable"

case "$ACTION" in
  -h|--help)
    usage
    exit 0
    ;;
  --status)
    echo "PCIe Root Port : ${RP_BDF}"
    if [[ -r "${RP_SYS}/current_link_speed" ]]; then
      echo "Link Speed     : $(cat "${RP_SYS}/current_link_speed") (width x$(cat "${RP_SYS}/current_link_width"))"
    else
      echo "Link Speed     : unavailable"
    fi
    if [[ -r "$AER_FILE" ]]; then
      echo "AER Correctable: RxErr=$(read_aer "$AER_FILE" RxErr), BadTLP=$(read_aer "$AER_FILE" BadTLP), BadDLLP=$(read_aer "$AER_FILE" BadDLLP), Total=$(read_aer "$AER_FILE" TOTAL_ERR_COR)"
    fi
    echo "Service State  : $(systemctl is-enabled nvme-pcie-gen3.service 2>/dev/null || echo 'not-installed')"
    exit 0
    ;;
  --enable|--disable)
    if [[ "$EUID" -ne 0 ]]; then
      echo "[-] ERROR: This action must be run as root (use sudo)." >&2
      exit 1
    fi
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac

if [[ "$ACTION" == "--disable" ]]; then
  echo "[*] Disabling and removing nvme-pcie-gen3.service..."
  systemctl disable --now nvme-pcie-gen3.service 2>/dev/null || true
  rm -f /etc/systemd/system/nvme-pcie-gen3.service /usr/local/sbin/set-nvme-pcie-gen3
  systemctl daemon-reload
  echo "[+] Removed. Default PCIe link negotiation will be restored on next reboot."
  exit 0
fi

# --enable
if ! command -v setpci >/dev/null 2>&1; then
  echo "[-] ERROR: 'setpci' not found. Install it with: sudo apt update && sudo apt install -y pciutils" >&2
  exit 1
fi

for f in set-nvme-pcie-gen3 nvme-pcie-gen3.service; do
  if [[ ! -f "${SCRIPT_DIR}/${f}" ]]; then
    echo "[-] ERROR: Companion file '${SCRIPT_DIR}/${f}' not found!" >&2
    exit 1
  fi
done

echo "=========================================================="
echo " Ventuno Q: Enable NVMe PCIe Gen 3 (8.0 GT/s) Stability Fix"
echo "=========================================================="

install -m 0755 "${SCRIPT_DIR}/set-nvme-pcie-gen3" /usr/local/sbin/set-nvme-pcie-gen3
install -m 0644 "${SCRIPT_DIR}/nvme-pcie-gen3.service" /etc/systemd/system/nvme-pcie-gen3.service
systemctl daemon-reload
systemctl enable nvme-pcie-gen3.service

sync
/usr/local/sbin/set-nvme-pcie-gen3 "$RP_BDF"

if [[ -r "$AER_FILE" ]]; then
  RX_BEFORE=$(read_aer "$AER_FILE" RxErr)
  TLP_BEFORE=$(read_aer "$AER_FILE" BadTLP)
  DLLP_BEFORE=$(read_aer "$AER_FILE" BadDLLP)
  echo "[*] Monitoring AER counters on ${RP_BDF} for 10 seconds..."
  sleep 10
  RX_AFTER=$(read_aer "$AER_FILE" RxErr)
  TLP_AFTER=$(read_aer "$AER_FILE" BadTLP)
  DLLP_AFTER=$(read_aer "$AER_FILE" BadDLLP)
  echo "[+] 10s AER delta: RxErr=+$((RX_AFTER - RX_BEFORE)), BadTLP=+$((TLP_AFTER - TLP_BEFORE)), BadDLLP=+$((DLLP_AFTER - DLLP_BEFORE))"
fi

echo "[+] Done! nvme-pcie-gen3.service is enabled and will apply on every boot."
