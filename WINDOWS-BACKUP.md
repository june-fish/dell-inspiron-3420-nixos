# Backup of firmware and drivers from the laptop's SSD

Taken on 2026-10-12 from the Dell Inspiron 14 3420's internal SSD, read-only,
before any plan to repartition it. **Location: `~/dell3420-windows-backup/`
on the desktop (`desktop`), outside this repository.** It contains Qualcomm and
Dell proprietary files: keep it private, do not commit or redistribute.

| File | What it is |
|---|---|
| `windows-drivers.tar` (963 MB) | From the Windows partition: `Windows/System32/DriverStore/FileRepository` (all driver packages, including every `qc*` Qualcomm one), `Windows/System32/drivers`, `qcdxkmsuc8180.mbn` (GPU zap shader), `qcvss8180.mbn`, `Windows/INF`, `Windows/Firmware`, `Apps`, `dell.sdr` |
| `nvme0n1p1.img`, `nvme0n1p3.img` (1 MiB each) | Raw images of the `ImageFV` and `BACKUP_ImageFv` partitions (ELF firmware volumes) |
| `nvme0n1p2.img`, `nvme0n1p4.img` (16 MiB each) | Raw images of the `ADSP` and `BACKUP_ADSP` partitions (FAT, `image/adsp.b00`... : the DSP firmware the UEFI loads itself) |
| `esp.tar` | Contents of the EFI system partition (Windows boot manager) |
| `partition-table.sfdisk` | `sfdisk -d` dump of the GPT, restorable with `sfdisk /dev/nvme0n1 < file` |

Not backed up: the Windows recovery partition (1.1 GiB), `C:\Recovery`
(3.1 GiB), and user data.

## The SSD has firmware partitions: do not wipe the whole disk

```
p1   1M  ImageFV          firmware volume (ELF)
p2  16M  ADSP             FAT with adsp.bNN, loaded by UEFI
p3   1M  BACKUP_ImageFv
p4  16M  BACKUP_ADSP
p5 230M  EFI system partition
p6 128M  Microsoft reserved
p7 237G  Windows (NTFS, label OS)
p8 1.1G  Windows recovery
```

Partitions 1-4 are read by the machine's firmware. Any future install must
leave them alone (delete/shrink only p5-p8). `ntfsresize` from Linux cannot
shrink p7 (it fails reading MFT record 16), so making room for a dual boot
has to be done from Windows Disk Management.

## Files Linux currently needs from Windows

- `qcwlan6800sc8180.inf_*/bdwlan.elf`: Wi-Fi board data; copied from the
  Windows partition at boot by `dell-wifi-board`, or given to the module as
  `firmware.wifiBoardFile`. Not stored in this repository.
- `qcdx8180.inf_*/qcdxkmsuc8180.mbn`: GPU zap shader; fetched from the
  Windows partition at boot by `dell-gpu-firmware`, not stored in the repo.
