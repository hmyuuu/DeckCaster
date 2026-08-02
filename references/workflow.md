# Dual-boot workflow

## Contents

1. Discovery
2. Capacity design
3. Backup checkpoint
4. Installation media
5. Offline resize
6. WinPE deployment
7. UEFI registration
8. Native boot validation

## 1. Discovery

Start with a whole-host view, resolve the candidate by model, serial, transport, and exact bytes, then run the inventory script with that explicit whole-disk path:

```bash
lsblk -b -e 7 -o NAME,PATH,MODEL,SERIAL,TRAN,RM,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS
scripts/deckcaster-inventory.sh --disk <verified-whole-disk>
```

Record the whole-disk byte size and GPT disk GUID as mutation assertions. Build a partition table with columns for number, start, end, bytes, GPT type, filesystem, label, UUID, PARTUUID, mounts, ownership, and planned action. Treat every unexplained partition as protected.

Measure actual Linux use rather than estimating from advertised disk capacity:

```bash
findmnt -no SOURCE,FSTYPE,OPTIONS /home
df -B1 /home
lsblk -b -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,PARTTYPE,PARTUUID,UUID,MOUNTPOINTS
efibootmgr -v
```

After choosing a target size and explicit headroom, bind the online preflight to the accepted identifiers:

```bash
scripts/deckcaster-preflight.sh \
  --disk <verified-whole-disk> \
  --expected-disk-bytes <exact-bytes> \
  --expected-disk-guid <gpt-disk-guid> \
  --linux-data <verified-linux-data-partition> \
  --expected-linux-uuid <filesystem-uuid> \
  --expected-linux-partuuid <partition-uuid> \
  --target-linux-gib <target-gib> \
  --headroom-gib <accepted-headroom-gib>
```

A passing result covers current identity, capacity, and right-edge topology only. It does not replace the mandatory offline filesystem check.

## 2. Capacity design

Choose the Linux target from measured used bytes plus operating headroom. A technically resizable filesystem is not necessarily comfortable at the minimum size.

For a custom Windows UEFI layout, normally allocate in this order:

1. Existing Linux partitions, unchanged.
2. Existing Linux data partition, shortened only from its right edge.
3. Windows-only FAT32 ESP, at least 200 MiB on 512/512e storage; 300 MiB is a practical target.
4. Microsoft Reserved partition, 16 MiB.
5. Windows NTFS partition.
6. Optional unallocated tail or WinRE partition when a valid `winre.wim` is available.

Do not copy sizes from a video or another handheld without reconciling disk bytes and current use.

## 3. Backup checkpoint

This phase is a hard gate. Save at minimum to a mounted directory on a different physical device:

```bash
findmnt -T '<external-backup-dir>'
lsblk -b -o NAME,PATH,MODEL,SERIAL,TRAN,SIZE,TYPE,MOUNTPOINTS
sudo sgdisk --backup='<external-backup-dir>/gpt-before.bin' '<verified-whole-disk>'
sudo dd if='<verified-linux-esp>' of='<external-backup-dir>/linux-esp-before.img' bs=4M status=progress conv=fsync
efibootmgr -v > '<external-backup-dir>/efiboot-before.txt'
lsblk -b -o NAME,PATH,SIZE,FSTYPE,LABEL,PARTTYPE,PARTUUID,UUID,MOUNTPOINTS > '<external-backup-dir>/lsblk-before.txt'
sudo blkid > '<external-backup-dir>/blkid-before.txt'
```

Image each relevant ESP with `dd` using an explicit source partition and output file. Confirm the backup mount does not resolve to the internal disk. Hash the artifacts, copy them to a second host when available, and run checksum verification against that copied set. If direct external storage is unavailable, a same-disk staging copy is acceptable only temporarily: transfer it over SSH or another verified channel and verify it off-device before any resize. A GPT backup is not a personal-data backup.

Record a checkpoint result containing destination identity, filenames, sizes, and checksum-verification status. Do not proceed if any artifact exists only on the disk being modified.

## 4. Installation media

Read `installation-media.md`. Before writing USB media, verify removable model, serial, transport, and exact size. Never select by `/dev/sdX` or `/dev/diskN` alone.

For a Ventoy-style device:

- use GPT when the target boots UEFI;
- include Windows/WinPE and an offline partition editor;
- copy the WIM under a simple ASCII filename when firmware or WinPE tooling is uncertain;
- hash ISO/WIM files on the source and again from the mounted USB after flushing/remounting.

A WIM is an image payload, not a bootable PE by itself. Carry a known-good x86-64 Windows Setup or WinPE ISO that provides DISM and BCDBoot, plus the separately verified WIM.

## 5. Offline resize

Boot an offline partition editor. Confirm the internal disk and complete protected layout again.

- Check the Linux filesystem before resizing.
- Preserve its start sector and filesystem UUID.
- Shrink from the right edge only.
- Review pending operations before applying once.
- Do not interrupt power or cancel filesystem rollback.

After resizing, boot Linux before Windows deployment and rerun inventory. Confirm protected partition identifiers, Linux mounts, free space, and UEFI order.

## 6. WinPE deployment

Identify disks and volumes by size and label:

```text
diskpart
list disk
select disk <verified internal disk>
detail disk
uniqueid disk
list partition
list volume
```

Compare the observed disk ID to the accepted GPT disk GUID and compare exact bytes, model, partition count, offsets, and sizes. A friendly disk number is not an assertion. Stop if WinPE reports a different identifier or if more than one disk could match.

Bind each temporary letter to both the verified disk and partition. For each planned target, select the partition, run `detail partition`, select its associated volume, run `detail volume`, and reconcile offset, size, filesystem, and label before `assign letter=S` or `assign letter=W`. `S:` must be the dedicated FAT32 Windows ESP; `W:` must be the intended NTFS Windows partition. Confirm the target NTFS volume is empty or contains only data explicitly approved for replacement. Never use `clean`, `convert gpt`, or a whole-disk format on the dual-boot disk.

Inspect and apply the intended image:

```text
dism /Get-WimInfo /WimFile:"E:\image.wim"
dism /Apply-Image /ImageFile:"E:\image.wim" /Index:1 /ApplyDir:W:\ /CheckIntegrity /Verify
bcdboot W:\Windows /s S: /f UEFI /l en-us /v
```

Replace letters, index, and locale from verified evidence. Using `/s S:` constrains BCDBoot to the selected ESP and may intentionally avoid creating or promoting an NVRAM entry.

## 7. UEFI registration

Boot Linux and mount the Windows ESP read-only. Verify both loader and BCD before creating NVRAM state:

```text
/EFI/Microsoft/Boot/bootmgfw.efi
/EFI/Microsoft/Boot/BCD
```

Create an entry only after binding disk, GPT GUID, partition PARTUUID, and loader to their verified identifiers. Inspect local option support first; do not use the non-portable `--index` option:

```bash
efibootmgr --help
sudo efibootmgr --create-only \
  --disk '<verified-whole-disk>' --part '<windows-esp-number>' \
  --label 'Windows (isolated)' \
  --loader '\EFI\Microsoft\Boot\bootmgfw.efi'
```

Re-read `efibootmgr -v` and identify the new `BootXXXX` entry by its disk-backed HD node, partition GUID, and loader path. `--create-only` avoids changing the persistent order. If the installed version lacks it, stop and consult that version's documentation; do not substitute `--create` without first capturing and preparing to restore the exact current `BootOrder`.

Keep Linux first. Test Windows with `sudo efibootmgr --bootnext <WindowsBootNumber>` or the firmware menu. Only after both systems boot natively should a persistent order be set explicitly with `sudo efibootmgr --bootorder <linux>,<isolated-windows>,<remaining-accepted-entries>`.

## 8. Native boot validation

In Windows:

1. Finish setup and driver installation.
2. Run updates and inspect Device Manager.
3. Disable hibernation/Fast Startup when Linux will access NTFS:

```powershell
powercfg.exe /hibernate off
shutdown /s /t 0
```

Back in Linux, confirm `BootCurrent`, persistent `BootOrder`, Linux filesystem health, and the expected partition IDs. Windows may create a standard `Windows Boot Manager` entry and promote it; restore Linux first deliberately rather than deleting entries immediately.
