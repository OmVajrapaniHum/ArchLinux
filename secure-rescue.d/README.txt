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
   |    +-- 02_ToolsRequired.sh     Tool checks & on-demand installation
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
     |                 +---> Mount /boot, copy scripts off /boot,
     |                       and run rescue-restore.sh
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
   Installs the scripts in /boot/scripts directory to make them
   easier accessible in the ArchISO environment.
   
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


RECOVERY GUIDE INSIDE ARCHISO
-----------------------------

When restoring from inside the ArchISO rescue environment, mounting /boot
and copying the scripts directory to a temporary folder before running
rescue-restore.sh keeps the scripts decoupled from /boot while /boot is
being mounted and restored:

1. Boot into the rescue environment:
   Select "Arch Linux Rescue (archiso)" in systemd-boot (or boot from
   external ArchISO media).

2. Inspect block devices and confirm partition assignments:
   lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS
   Typical layout:
   - ROOT:              /dev/sdc3 (ext4)
   - BOOT:              /dev/sdc1 (vfat)
   - DATA (/home/data): /dev/sdb1 (xfs)

3. Mount /boot and copy the scripts folder off the boot partition:
   mkdir -p /mnt/boot-src /tmp/rescue-scripts
   mount /dev/sdc1 /mnt/boot-src
   cp -a /mnt/boot-src/scripts/. /tmp/rescue-scripts/
   umount /mnt/boot-src

4. Run rescue-restore.sh from the copied scripts directory:
   cd /tmp/rescue-scripts
   ./rescue-restore.sh
   Follow the interactive device prompts:
   - ROOT:              sdc3 (or /dev/sdc3)
   - BOOT:              sdc1 (or /dev/sdc1)
   - DATA (/home/data): sdb1 (or /dev/sdb1)
   rescue-restore.sh mounts the partitions under /mnt, /mnt/boot, and
   /mnt/home/data, verifies restore-system.sh, and runs it inside
   arch-chroot /mnt.

5. Select a snapshot and confirm restoration:
   Choose 1-3 (or press Enter for 'latest') and type 'yes' when asked to
   overwrite / and /boot.

6. Unmount and reboot:
   Once restore finishes cleanly, exit /tmp/rescue-scripts, unmount /mnt,
   and reboot:
     cd /
     umount -R /mnt
     reboot