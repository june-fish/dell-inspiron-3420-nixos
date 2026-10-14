# Dell Inspiron 14 3420 (sc8180xp) on Linux: hardware status

Updated 2026-10-13. Details and evidence for every line are in
`BOOT-RESULTS.md`; this file is the short version.

| Hardware | State | Notes |
|---|---|---|
| Boot | Works | GRUB + device tree from USB; `acpi=off` |
| CPUs, frequency scaling | Works | 8 cores, 0.3-1.77 / 0.83-3.15 GHz |
| Temperatures, throttling | Works | tsens; passive trip 90 C; no power-off trip yet |
| Display | Works (firmware framebuffer) | simpledrm, 1920x1080; native eDP driver researched (`usb-test/display/`), untested |
| Backlight | Works | `/sys/class/backlight/backlight` |
| GPU (Adreno 680) | Works | GNOME renders on it; zap shader fetched from Windows at boot |
| Internal keyboard, touchpad | Works | I2C HID |
| NVMe SSD | Works at 2 of 4 lanes | 664 MB/s; four-lane attempt failed |
| Wi-Fi | Works | board file bundled |
| USB-A, USB 2 on USB-C | Works | |
| USB 3 speed, USB-C orientation | Not working | needs QMP PHY + Type-C plumbing |
| RTC | Works | offset from UEFI variable |
| Battery, charging status | Works in the ADSP tree | Linux boots the ADSP itself |
| USB-C port control (UCSI) | Ports register | but starting the ADSP powers off the USB-C port in use; needs a replug test by hand |
| Lid switch | Unclear | ACPI confirms TLMM 121; one test saw no change, but the poll probably started after the lid was already reopened. Retest |
| Power key | Described, disabled | changes reboot behaviour; test with someone present |
| Bluetooth | Not working | chip's BT core never answers; enable line alone is not enough |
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
