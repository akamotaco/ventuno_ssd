# Qualcomm Dragonwing / Ventuno Q: NVMe Rootfs Migration

Script to clone the root filesystem of an **Arduino Ventuno Q** from the internal 64 GB eMMC to an M.2 NVMe SSD.

Speedup from using Gen4x4 M.2 NVMe [are roughly 20x](https://youtu.be/_uOX5mGrvH0?t=154).

> [!TIP]
> Read the complete hardware breakdown and architecture post:
> [Ventuno Q NVMe Migration blog](https://martincerven.com/posts/ventuno_ssd_install/)

---

## Prerequisites

1. An M.2 NVMe SSD installed on the board.
2. The board must be currently running from the internal eMMC (`/dev/mmcblk0p71`).
3. Root access (`sudo`).

> [!CAUTION]
> SSD will be formatted during migration - use fresh SSD or back up your data!

---

## Usage

```bash
git clone https://github.com/martincerven/ventuno_ssd.git
cd ventuno_ssd
chmod +x migrate_to_nvme.sh
sudo ./migrate_to_nvme.sh
```

The script will automatically:

* Verify disk space and partition boundaries.
* Ensure required storage modules (`nvme`, `nvme_core`) are in the initramfs.
* Format the NVMe SSD with optimal 1 MiB alignment.
* Clone the live rootfs via an isolated bind mount (`rsync -axHAWX`).
* Update `/etc/fstab` on the SSD while preserving calibration partitions (`/var/persist`).
* Configure GRUB on the eMMC (`zz-nvme-root.cfg`) to append the root UUID handoff while preserving all board hardware flags.



Once the script prints `[SUCCESS]`, reboot the system:

```bash
sudo reboot
```

---

## Verification

After rebooting, confirm the active root filesystem:

```bash
findmnt /
```

Expected output:

```text
TARGET SOURCE         FSTYPE OPTIONS
/      /dev/nvme0n1p1 ext4   rw,noatime,discard,errors=remount-ro
```

Confirm available storage capacity:

```bash
df -h /
```

---

## Post-Migration: Automatic Kernel Sync

> [!WARNING]
> **Experimental:** Automatic kernel/boot sync is still under hardware validation across real kernel `apt upgrade` cycles. Keep a rollback path ready (see [Emergency Rollback](#emergency-rollback)) and check [TODO](#todo) below.

Because GRUB loads the initial kernel binary from the eMMC, future kernel upgrades (`apt upgrade`) need to mirror updated `/boot` files back to the eMMC.

`migrate_to_nvme.sh` automatically installs and enables:

1. `/usr/local/sbin/sync-boot-emmc` (syncs `/boot` changes from NVMe to eMMC, validates the NVMe root handoff, keeps GRUB's `search --fs-uuid` pointed at eMMC, and backs up the previous eMMC `grub.cfg` to `/boot/grub/grub.cfg.bak`).
2. `/etc/apt/apt.conf.d/99-sync-boot-emmc` (`DPkg::Post-Invoke` hook).
3. `sync-boot-emmc.service` (systemd shutdown/reboot safety net).

You can also trigger a manual sync at any time:

```bash
sudo /usr/local/sbin/sync-boot-emmc --force
```

---

## Emergency Rollback

If you ever need to revert to booting from the internal eMMC:

* **From the GRUB menu (serial console / HDMI) — recommended:**

  1. Interrupt the 3-second boot countdown.
  2. Press <kbd>e</kbd> on the default entry.
  3. Remove the trailing `root=UUID=... rootdelay=2` from the `linux` command line (leaving the first eMMC `root=UUID=...` intact).
  4. Press <kbd>Ctrl</kbd>+<kbd>X</kbd> to boot directly into eMMC.
  5. Once booted into eMMC, make the rollback permanent:

     ```bash
     sudo rm /etc/default/grub.d/zz-nvme-root.cfg
     sudo update-grub
     sudo reboot
     ```

  > [!TIP]
  > If GRUB ever drops to a `grub>` prompt after a broken update, you can load the previous eMMC GRUB configuration with:
  > `configfile /boot/grub/grub.cfg.bak`

* **From terminal (when currently booted on eMMC):**

  ```bash
  sudo rm /etc/default/grub.d/zz-nvme-root.cfg
  sudo update-grub
  sudo reboot
  ```

  > [!NOTE]
  > Running `update-grub` while booted on **NVMe** generates `root=UUID=<NVME_UUID>` as the primary root device and will keep booting NVMe even without `zz-nvme-root.cfg`. To roll back permanently from terminal, boot into eMMC via the GRUB menu first (above), then run the commands on eMMC.

---

## TODO

- [ ] **End-to-end verification of Automatic Kernel Sync after a real kernel `apt upgrade`.**
  - [x] `sync-boot-emmc` and `sync-boot-emmc.service` added to the repo and installed by `migrate_to_nvme.sh`.
  - [x] Fix initial migration ordering so SSD receives the updated `grub.cfg` and initial `boot-sync.hash` (preventing the first `apt install` from overwriting eMMC with a stale pre-migration `grub.cfg`).
  - [x] Patch eMMC-bound `grub.cfg` during sync so `search --fs-uuid --set=root` stays on eMMC and GRUB menu rollback keeps working even after `update-grub` runs on NVMe.
  - [ ] Confirm the shutdown service still has the eMMC blocks writable and mounted at the point it runs (ordering vs. `umount.target`).
  - [ ] Confirm there is enough free space on eMMC after several kernel generations.
  - [ ] Confirm a real `apt upgrade` that installs a new kernel + initramfs boots cleanly into the new kernel on NVMe afterwards.
