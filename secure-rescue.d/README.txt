ARCHLINUX MAINTENANCE & RESCUE SCRIPTS
======================================

POSIX-compliant /bin/sh scripts for installation, snapshot backups,
system restoration, and a self-contained ArchISO rescue entry under
systemd-boot.


WHY THIS ARCHITECTURE
-------------------
- No BTRFS (KISS & Reliability): Uses ext4 on /, vfat on /boot, and
  xfs on /home and /home/data paired with rsync (--link-dest) hardlink
  snapshots instead of subvolumes or copy-on-write complexity.
- No Timeshift (Too Heavy & Opinionated): Avoids Timeshift's extra
  abstraction layers, background assumptions, and configuration overhead
  in favor of direct, transparent rsync snapshots and simple rotation
  with full control over paths, exclusions, and exit behavior.
- No Rescue USB Stick Required: Stages the ArchISO image, kernel, and
  initramfs on /boot/archiso and boots it directly from systemd-boot
  (via UUID, img_loop, and copytoram).
- POSIX /bin/sh & DRY Design: Strict POSIX /bin/sh (shellcheck and shfmt
  clean), flat control flow, shared helpers in common/, and compact
  loops using IFS and set --.


SYSTEM & PROJECT LAYOUT
-----------------------

  [sda] (931.5G)
   +-- sda1 -----------------> /home (xfs)

  [sdb] (931.5G)
   +-- sdb1 -----------------> /home/data (xfs)
                                +-- backups/
                                     +-- latest -> <YYYYMMDD_HHMMSS>
                                     +-- <YYYYMMDD_HHMMSS>/ (or .incomplete)

  [sdc] (465.8G)
   +-- sdc1 -----------------> /boot (vfat / ESP / systemd-boot)
   |                            +-- loader/entries/archiso.conf
   |                            +-- archiso/
   |                                 +-- archlinux-x86_64.iso
   |                                 +-- vmlinuz-linux
   |                                 +-- initramfs-linux.img
   +-- sdc2 -----------------> [SWAP]
   +-- sdc3 -----------------> / (ext4)

  Project Root (secure-rescue.d)
   +-- common/
   |    +-- 00_global_variables.sh   Global constants, paths & defaults
   |    +-- 01_output_formatted.sh   Structured logging (Log, [ 4-CHAR-LABEL ])
   |    +-- 02_tools_required.sh     Tool checks & on-demand installation
   |    +-- 03_rescue_restore.sh     Device prompting & target mount helpers
   |    +-- 04_prerequisite.sh       Requirement validation (Required)
   +-- install.sh                    Initial system setup / installation
   +-- snapshot-system.sh            Incremental snapshot of / and /boot
   +-- restore-system.sh             Restore snapshot onto target system
   +-- rescue-restore.sh             Interactive partition prompt, mount & restore
   +-- setup-archiso-rescue.sh       Fetch/verify ISO, stage kernel/initramfs,
                                     write systemd-boot entry
   +-- README.txt                    Combined plain-text documentation


BOOT & RESCUE FLOW
------------------

  Power On / UEFI Firmware
          |
          v
  +-----------------------+
  |     systemd-boot      |  (/boot / sdc1)
  +-----------+-----------+
              |
     +--------+--------+
     |                 |
     v                 v
+---------+    +---------------+
|  Arch   |    | Arch Linux    |
|  Linux  |    | Rescue        |
| (sdc3)  |    | (archiso +    |
+----+----+    |  copytoram)   |
     |         +-------+-------+
     |                 |
     |                 +---> Interactive recovery via rescue-restore.sh
     |                       (PromptDevice -> MountTarget -> restore)
     |
     +---> Normal operation & snapshots via snapshot-system.sh
           (rsync + --link-dest -> /home/data/backups, rotation)


REQUIREMENTS
------------

- Root privileges (sudo or root shell) for system, boot, and backup
  operations.
- Required tools (rsync, curl, sha256sum, blkid, findmnt, mount, umount,
  awk, mktemp, arch-chroot, etc.) are checked and installed on demand
  via common/ helpers.
- /home/data (e.g. sdb1) must be mounted when creating snapshots.


USAGE
-----

1. Setup / installation:
   sudo ./install.sh

2. Snapshot backup (snapshot-system.sh):
   Backs up / and /boot (excluding /archiso/* and pseudo/temporary
   filesystems) to /home/data/backups/<YYYYMMDD_HHMMSS>, reuses the last
   completed snapshot via --link-dest, rotates old snapshots (default:
   max. 3), and updates /home/data/backups/latest. Incomplete runs keep
   .incomplete until finished and are ignored as reference snapshots.
   sudo ./snapshot-system.sh

3. System restore (restore-system.sh):
   Restores snapshot data onto a running or prepared system.
   sudo ./restore-system.sh

4. Rescue restore (rescue-restore.sh):
   Prompts for target partitions, mounts them, and restores from backup.
   Typical devices on this workstation:
   - ROOT:              /dev/sdc3 (or sdc3)
   - BOOT:              /dev/sdc1 (or sdc1)
   - DATA (/home/data): /dev/sdb1 (or sdb1)
   sudo ./rescue-restore.sh

5. Stage ArchISO rescue entry (setup-archiso-rescue.sh):
   Verifies sha256sums.txt against /boot/archiso/archlinux-x86_64.iso
   (downloading again if missing or mismatched), copies vmlinuz-linux and
   initramfs-linux.img to /boot/archiso/, and writes
   /boot/loader/entries/archiso.conf with copytoram. Reboot and pick
   "Arch Linux Rescue (archiso)" in systemd-boot when needed.
   sudo ./setup-archiso-rescue.sh