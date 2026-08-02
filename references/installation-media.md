# Installation media and WIM staging

## Contents

1. Separate boot environment from image payload
2. Identify the removable device
3. Build or refresh the USB
4. Copy and verify payloads
5. Hand off from Mac to handheld
6. Validate in WinPE

## 1. Separate boot environment from image payload

A custom `.wim` normally contains an installable Windows image; it is not a bootable WinPE image by itself. Prepare both:

- a known-good x86-64 Windows Setup or WinPE ISO that supplies DISM, DiskPart, and BCDBoot;
- the custom WIM, inspected for image count, architecture, language, build, and expected expanded size;
- an offline partition editor such as GParted Live when Linux must be shrunk;
- a checksum manifest and a short offline command guide.

Do not assume WIM index 1, a drive letter, or the presence of `winre.wim`. Inspect each on the actual payload.

## 2. Identify the removable device

On macOS, begin read-only:

```bash
diskutil list external physical
diskutil info /dev/diskN
system_profiler SPUSBDataType
```

Record the USB vendor/model, protocol, exact bytes, current partition map, and volume names. Disconnect other removable disks when practical. Re-run the inventory immediately before any partition-table write; device numbers can change after reconnecting.

On Linux, use:

```bash
lsblk -b -e 7 -o NAME,PATH,MODEL,SERIAL,TRAN,RM,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS
```

Refuse the write if size, transport, removability, or model differs from the accepted target. Never choose a USB merely because it is `disk2`, `/dev/sdb`, or the only currently mounted volume.

## 3. Build or refresh the USB

Prefer a current official Ventoy release or another maintained UEFI-capable method. Follow that tool's supported host instructions. Use GPT for a UEFI-only handheld unless its documented firmware requirements say otherwise.

Before invoking an installer:

1. Show the resolved whole-device identity and all child volumes.
2. Unmount or eject only that verified device as the installer requires.
3. State that the USB partition table and its contents will be replaced.
4. Require explicit authorization for the resolved whole-device target.
5. Re-inventory the result and verify that the internal Mac/PC disks were untouched.

Installing or reinstalling Ventoy is destructive to the selected USB. Updating an existing installation may preserve its data partition, but back it up anyway. Do not `dd` an ISO over a Ventoy disk after installation.

## 4. Copy and verify payloads

Use the Ventoy data volume for ISO/WIM payloads. A WIM larger than 4 GiB cannot live on FAT32; prefer the installer's normal exFAT/NTFS data volume or deliberately split the WIM with a supported imaging tool. Do not silently truncate or recompress the image.

Use simple ASCII filenames when WinPE path handling is uncertain. Hash on the source, copy, flush/eject, reconnect, and hash the mounted USB copy:

```bash
shasum -a 256 /path/to/windows.iso /path/to/gparted.iso /path/to/custom.wim
shasum -a 256 /Volumes/UUSB/windows.iso /Volumes/UUSB/gparted.iso /Volumes/UUSB/custom.wim
```

Compare exact digests, not file sizes alone. Keep the checksum manifest on both the host and USB. macOS may expose only Ventoy's data partition; that does not prove its hidden EFI partition is missing.

On Linux, use the native checksum tool and force a real unmount/remount before the destination check:

```bash
sha256sum '/path/to/windows.iso' '/path/to/gparted.iso' '/path/to/custom.wim'
sync
udisksctl unmount -b '<verified-ventoy-data-partition>'
udisksctl mount -b '<verified-ventoy-data-partition>'
findmnt -S '<verified-ventoy-data-partition>'
sha256sum '<remounted-usb-path>/windows.iso' '<remounted-usb-path>/gparted.iso' '<remounted-usb-path>/custom.wim'
```

If `udisksctl` is unavailable, unmount and remount with the platform's normal tool while preserving the same verified partition identity. Do not hash a stale pre-copy mount or rely on a buffered copy completion message.

## 5. Hand off from Mac to handheld

Keep the USB attached to the Mac until all copies and post-remount hashes pass. Then eject the whole device cleanly:

```bash
diskutil eject /dev/diskN
```

Only after macOS reports successful ejection should the USB be moved to the powered-off handheld. Connect AC power, attach the USB, open the firmware boot menu, and choose the UEFI USB entry. Preserve the verified SteamOS boot entry and internal-disk layout.

## 6. Validate in WinPE

Before applying anything:

```text
dism /Get-WimInfo /WimFile:"E:\custom.wim"
diskpart
list disk
select disk <verified internal disk>
detail disk
list partition
list volume
```

Reconcile image metadata, internal-disk bytes, partition sizes, labels, and the planned Windows ESP/MSR/NTFS group. Drive letters are temporary observations. Assign letters only after this reconciliation, and never run `clean`, `convert gpt`, or a whole-disk format on the preserved dual-boot disk.

If WinPE cannot read the USB, internal NVMe, keyboard, or network, stop and add the appropriate signed storage/input driver or use another PE. Do not compensate by selecting an unidentified disk.
