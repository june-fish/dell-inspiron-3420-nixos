# Dell Inspiron 14 3420 (sc8180xp) on Linux: hardware status

Updated 2026-10-13. Details and evidence for every line are in
`BOOT-RESULTS.md`; this file is the short version.

| Hardware | State | Notes |
|---|---|---|
| Boot | Works | GRUB + device tree from USB; `acpi=off` |
| CPUs, frequency scaling | Works | 8 cores, 0.3-1.77 / 0.83-3.15 GHz |
| Temperatures, throttling | Works | tsens; passive trip 90 C; no power-off trip yet |
| Display | Works natively, plus external monitors (default `display` entry) | msm DPU + eDP on `sc8180xp-dell-display.dtb`, `msm.kms_no_iommu=1 cma=256M`, VBIF memtype fix in the kernel; fbcon and GPU (kmscube) on the panel. External DisplayPort over USB-C (dock) works with two kernel fixes to pmic_glink_altmode for sc8180x. Other entries and the GNOME stick system still use simpledrm on the firmware framebuffer |
| Backlight | Works | `/sys/class/backlight/backlight` |
| GPU (Adreno 680) | Works | GNOME renders on it; zap shader fetched from Windows at boot |
| Internal keyboard, touchpad | Works | I2C HID |
| NVMe SSD | Works at 2 of 4 lanes | 664 MB/s; four-lane attempt failed |
| Wi-Fi | Works | board file bundled |
| USB-A, USB 2 on USB-C | Works | |
| USB 3 speed, USB-C orientation | Works (`typec` tree, default `display` entry) | QMP combo PHYs as orientation switches, PI3USB102 SBU muxes, pmic_glink connector graphs (same Type-C design as the Lenovo Flex 5G); stick at 5 Gb/s, dock hub at 10 Gb/s |
| RTC | Works | offset from UEFI variable |
| Battery, charging status | Works in the ADSP tree | Linux boots the ADSP itself |
| USB-C port control (UCSI) | Works | with the `typec` tree the stick no longer drops off when the ADSP starts |
| Lid switch | Works | TLMM 121, low when closed (logind ignores it on purpose for now) |
| Power key | Works | KEY_POWER on press/release; reboots still come back with its driver loaded |
| Bluetooth | Not working | ACPI rails say a separate WCN3998 on uart13; with its LDOs, enable and RF clock it still never answers |
| Audio | Headphones work; mics found | WCD9340 codec over SLIMbus; tone heard in earbuds. The two microphones (DMIC0/1) record noise, not yet checked with real sound. Speakers: amplifiers not found |
| Camera | Not started | |
| Watchdog | Works | hung test boots reset themselves; test boots without network reboot after ~4 min |
| Suspend | Not started | all sleep states are refused on purpose |
| ZFS | Works (tested) | pinned OpenZFS commit, see `zfs-master.nix` |
| Install to SSD | On hold | SSD has firmware partitions; Windows must be shrunk from Windows |

## What is on the USB stick

- Live image (runs from RAM). Entries: `known-good`, and `test` (ADSP tree:
  battery/charging, but the stick drops off USB once the ADSP starts).
- A full NixOS + GNOME system (root on the stick, user `june`, password
  `dell3420`, SSH keys installed), Adreno-rendered.
- Boots alternate between `known-good` and the GNOME system.

## Device trees (`usb-test/`), each layered on the previous

`usb` -> `usbc` -> `pcie` -> `wifi` -> `kbd` -> `gpu` -> `hw` (cpufreq, lid)
-> `bt` (SMMU pass-through helper; Bluetooth disabled) -> `pmic` (RTC,
backlight) -> `thermal` (default; includes the watchdog) -> `adsp-probe`
-> `adsp` -> `audio-apr` -> `audio-dsp` -> `audio-codec` -> `audio`.

## Local kernel patches (`linux/`, branch `dellimg`)

QSEECOM allow-list entry, I2C GENI `no_dma`, rpmhpd keeps boot votes with
`pd_ignore_unused`, firmware-SMMU pass-through helper, UCSI registration
retry, `qcom_wdt.early_enable`. Kernel config: `DRM_SIMPLEDRM=y`, `DMABUF_DEBUG=n`.
