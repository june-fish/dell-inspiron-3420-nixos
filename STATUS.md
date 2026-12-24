# Dell Inspiron 14 3420 (sc8180xp) on Linux: hardware status

Updated 2026-12-12.

| Hardware | State | Notes |
|---|---|---|
| Boot | Works | GRUB + device tree from USB, or the installed system's own GRUB on the SSD (DELLBOOT, p9); `acpi=off` |
| CPUs, frequency scaling | Works | 8 cores, 0.3-1.77 / 0.83-3.15 GHz |
| Temperatures, throttling | Works | tsens; passive trip 90 C, critical 110 C on all zones; 3 min all-core load peaks at 56 C with no throttling. PMIC die temperatures with alarms (pmc8180/pmc8180c thermal zones) and six board thermistors (`board_thermistors` hwmon) since generation 52 |
| Display | Works natively, plus external monitors (default `display` entry) | msm DPU + eDP on `sc8180xp-dell-display.dtb`, `msm.kms_no_iommu=1 cma=256M`, VBIF memtype fix in the kernel; fbcon and GPU (kmscube) on the panel. External DisplayPort over USB-C (dock) works with two kernel fixes to pmic_glink_altmode for sc8180x. GNOME on the SSD system drives the panel and a 1680x1050 dock monitor through msm (needed a dumb-buffer size fix for freedreno imports). Other live entries still use simpledrm |
| Backlight | Works | `/sys/class/backlight/backlight` |
| GPU (Adreno 680) | Works | GNOME renders on it; zap shader fetched from Windows at boot. CCU translation faults fixed 2026-12-11 with 64 KiB-aligned GPU addresses (`msm.gem_iova_align=65536`, dellimg kernel) |
| Touchscreen | Works (tested by hand 2026-12-11) | Melfas HID-over-I2C on i2c1 0x34 (`hid-multitouch 1FD2:B005`); LDO4_C must be voted at exactly 3.300 V (dellimg kernel regulator change) |
| Internal keyboard, touchpad | Works | I2C HID |
| NVMe SSD | Works at x4 on the installed system | firmware-trained Gen3 x4 link used through a generic ECAM host (`sc8180xp-dell-ssd.dtb`, kernel `snps,dw-pcie-ecam-rp`): 2.1 GB/s sequential vs 1.5 GB/s at x2 with qcom-pcie; INTx only (one queue, 67k vs 77k 4K IOPS). Live/USB boots still use qcom-pcie at x2 |
| microSD slot | Works (2026-12-12): card detect, automount, UHS-I SDR104 at 1.8 V (60-64 MB/s read on a SanDisk 128 GB card, 23 MB/s before in high-speed mode) | ACPI SDC2 (QCOM2466): sdhci-msm (sm8150 node), L17E 2.96 V card / L6C 1.8-2.95 V I/O rails, card detect TLMM 96 active low; GCC SDCC RCGs needed CLK_OPS_PARENT_ENABLE (kernel fix); the UHS modes are enabled in the device tree because the controller's capability register leaves them out |
| Wi-Fi | Works | board file copied from the Windows partition at boot (`bdwlan.elf`), or set `firmware.wifiBoardFile` (README); QCA6390 (ath11k) on 5 GHz: 1170 Mbit/s link, 83 down / 188 up measured (2026-10-15) |
| USB-A, USB 2 on USB-C | Works | |
| USB 3 speed, USB-C orientation | Works (`typec` tree, default `display` entry) | QMP combo PHYs as orientation switches, PI3USB102 SBU muxes, pmic_glink connector graphs (same Type-C design as the Lenovo Flex 5G); stick at 5 Gb/s, dock hub at 10 Gb/s |
| RTC | Works | offset from UEFI variable |
| Battery, charging status | Works in the ADSP tree | Linux boots the ADSP itself; strings decoded (BYD, DELL 2VKW931T; firmware pads with Z/?) since kernel c94e508b |
| USB-C port control (UCSI) | Works | with the `typec` tree the stick no longer drops off when the ADSP starts |
| Fn hotkeys | Works (volume up/down and brightness keys confirmed by hand 2026-12-12) | The keyboard controller (ENE, `hid-over-i2c 6243:0001`) sends volume/mute/brightness/media keys as a consumer-control report and the airplane key as a wireless-radio button; both land in the keyboard's evdev node. A vendor report (0xFF00) reaches hidraw only. No keyboard backlight on this model |
| Embedded controller | Kernel driver (`dell-inspiron-3420-ec`, dellimg kernel) | Second interface of the ENE controller: I2C 0x70 on ACPI `IC10` (`i2c@a84000`, `usb-test/ec`), event line on TLMM 8. Same protocol as the Yoga C630 EC. The driver does what the ACPI tables make Windows do: it sets the "OS present" flag while bound, sends the screen-off/on and standby entry/exit notifications around system sleep (`standby_notify` module parameter), and fetches the EC's events. That is all this EC offers: its RAM holds no battery, fan, thermal or keyboard-backlight data (battery and charger are on the PMIC side, `qcom_battmgr`), and its SMBus bridge has nothing behind it, so there is no charge-limit control either. `dell-ec` reads the RAM through the driver's regmap. Tested on a real boot 2026-12-12 (module autoloads, OS-present set); a charger plug raised no event on TLMM 8 yet |
| Fingerprint reader, WWAN, SLPI sensors, HDMI | Not fitted | Windows never enumerated any of them on this unit (SYSTEM hive); the Goodix fingerprint driver in the driver store is for an optional part. Confirmed on the chassis (2026-12-12): no fingerprint sensor |
| LEDs | Nothing left to drive | Confirmed on the chassis (2026-12-12): no other LEDs, so the PMIC LED device in the ACPI tables (`HWN0`) has nothing behind it |
| Hardware video codec (Venus) | Decode works with the opt-in tree; not in the default tree | Kernel port of the Iris1 generation to mainline venus (dellimg kernel) plus the firmware from the Windows driver store. Set `hardware.dell-inspiron-14-3420.deviceTree = "sc8180xp-dell-ssd-venus.dtb"`. Booted and tested 2026-12-14: firmware loads at boot; H.264 at 720p and 1080p, HEVC and VP9 at 1080p and VP8 at 720p decode bit-exact against software through V4L2 (ffmpeg `*_v4l2m2m`); the codec runtime-suspends when idle; s2idle suspend and resume work with it bound. 2160p HEVC decodes bit-exact too (2026-12-22, 46 runs): the corrupt frames came from the 240 MHz core clock point, which 2160p30 selected and which corrupts HEVC at 1080p as well when forced; the tree has no 240 MHz operating point any more, so 2160p runs at 338 MHz. The tree also enables the multimedia NoC interconnect provider, with the display's and the codec's bandwidth paths (active-only votes): the provider used to hang the machine because nothing voted for the bus the display scans out through. With it, the bus clock the firmware left voted for the display is released in sleep (the DDR sleep counter moved for the first time in one 30 s cycle; drain not measured). Encode does not work yet: the Iris1 encoder also needs the second hardware block (vcodec1 GDSC, MVS1 and AXI1 clocks), which this tree does not power; with it powered the block's first memory read ends in a bus error ("CVP access fault"), with or without the bandwidth votes, and without an SMMU safety net that resets the machine. A firmware that stops answering no longer blocks system suspend (untested on a real hang). Unbinding and binding the driver again works (the firmware now power-collapses before it is stopped; before, about half of the binds after an unbind failed with -110 "failed to reset venus core"); a failed probe now powers the codec down |
| TPM 2.0 (firmware TPM) | No driver | ACPI TPM2 start method 9 in TrustZone; nothing in mainline speaks it and the machine boots with `acpi=off` |
| Lid switch | Works | TLMM 121 (PDC pin 89); needed the PDC dual-edge errata in pinctrl-sc8180x; wakes from s2idle |
| Power key | Works | KEY_POWER on press/release; reboots still come back with its driver loaded |
| Bluetooth | Works (2026-12-11): tested by hand: phone pairing both ways, headphone playback (also with Wi-Fi busy), headset mic, pairings kept across reboot, airplane mode; classic Bluetooth keyboard (Logitech K380) pairs, types and reconnects after a power-cycle and a reboot (2026-12-12); LE mouse/keyboard untested | QCA6390's Bluetooth half on uart13 (hci_qca, 3.2 Mbaud, linux-firmware `qca/htbtfw20.tlv` + `htnv20.bin`). BT_EN is TLMM 170, an eGPIO that firmware does not hand to Linux: the kernel now claims it (pinctrl-sc8180x eGPIO support, dellimg kernel); before that the pad never moved. The chip has no address of its own, so a service sets one derived from the machine id (`bluetoothAddress` option). WLAN_EN is 169: never request it. Suspend: before kernel `dellimg-7.4-clean-v6` an s2idle suspend could kill Bluetooth until a reboot (`irq N: nobody cared` in `qcom_geni_serial_suspend`, then `hci0: command ... tx timeout`). Stopping the receiver leaves the serial engine's cancel interrupt pending, and the handler refused interrupts of a port already marked suspended; when the suspending task ran on the CPU that takes the UART interrupt, the interrupt stormed until the kernel disabled it. It does not depend on the device tree. Fixed by a patch posted to linux-arm-msm on 2026-10-21 ("serial: qcom-geni: Clear pending IRQs while suspended", not merged upstream yet): 40 of 40 s2idle cycles clean, 10 of them with the suspending task pinned to that CPU, which stormed at once on the old kernel (2026-12-23) |
| Audio | Headphones + jack detection work; internal mics work; **speakers silent, under investigation** | WCD9340 codec over SLIMbus. Headphones verified by ear (2026-10-17/18): clean at normal volume (a half-seated plug trips the HPH over-current comparator and crackles). Jack insertion/removal detected, impedance measured (32 ohm) after the kernel fix for the MBHC ADC registers; a 3-pole plug is still reported as a headset. TLMM 125 = ground/mic swap switch, driven by the codec driver (`us-euro-gpios`). DMIC0/1 record real sound. Speakers: two WSA8815 on the codec's SoundWire master (unique ID 3 on codec GPIO 2, ID 4 on codec GPIO 1), supplied by L14E, which is an on/off-only RPMh resource here and was never switched on from Linux until the kernel learned to send it enable votes only. Both amplifiers attach and their status registers show a test tone playing, but nothing is audible (listening test 2026-12-12): silent, under investigation. UCM device `Speaker`, chosen when the jack is empty; the level is held down (digital -12 dB against the amplifier driver's fixed +12 dB) because Linux has no speaker protection. The codec's SoundWire controller does not restart from a clock stop; the kernel resets it instead. |
| Camera | Works | USB UVC `0c45:6739` "Integrated_Webcam_FHD": 1080p30 MJPEG, YUYV up to 1080p5; PipeWire lists it (V4L2 and libcamera) |
| Watchdog | Works | hung test boots reset themselves; test boots without network reboot after ~4 min |
| Suspend | s2idle works through systemd undocked and docked (2026-10-23), **dock monitor kept across sleep**; closing the lid is ignored for now (2026-12-12), battery drain in sleep is being worked on: about 0.20 W asleep (four runs overnight, 2026-12-23: 0.190 to 0.198 W) with the panel supply switched off in sleep and the display's bus votes dropped in sleep (0.23 W before that, 1.67 W before any sleep work) | The display GDSC is kept on through sleep (`core.sleep_keep_on=mdss_gdsc`): powering it off under a live DP alt-mode link hung every sleep. GNOME idle suspend stays off |
| ZFS | Works (tested), not used | pinned OpenZFS commit, see `images/zfs-master.nix`; the SSD install uses btrfs |
| Install to SSD | Done (2026-10-15) | NixOS + GNOME on btrfs (p10: `@`, `@home`, `@var`, `@nix`), GRUB on DELLBOOT (p9), Windows shrunk to 52 GiB and still in the boot menu |

## Power (on battery, idle, backlight 0)

Idle CPU: systemd 260's udevd re-parsed all udev rules about once a second
on NixOS (symlinked /etc/udev/rules.d), 87 % of a core; fixed with a real
rules directory (activation step). The system now idles at about 8 % of one
core instead of 110 %. eDP PSR enters self-refresh but blanks the panel: off.
Idle wakeups (detached 10 s trace at the greeter): 190 -> 131 task
wakeups/s after ath11k's monitor-ring timer backs off while idle (62 -> 5/s),
qcom_battmgr rate-limits battery change events (ADSP glink 77 -> 35/s) and
KFENCE sampling is off. Left: DPU vblank irq 60/s (always on by design),
tailscaled ~27/s. Cluster idle: upstream's cluster states are OS-initiated
requests (the firmware rejects them in platform-coordinated mode). The
installed tree uses OS-initiated mode with the PSCI power domains; the
cluster states are entered in s2idle. The SoC's own sleep states (AOSS, CX)
are still not reached; sleep is down to about 0.20 W all the same, mostly
from switching off what Linux left on (the panel supply) and dropping the
display's bus votes in sleep, which lets DDR enter its low-power state:
docs/sleep.md.

About 3.2 W at the login screen (from 4.4-4.7 W on 2026-10-15): ASPM -1.1 W,
interconnect providers -0.4 W (on by default since 2026-10-17), USB runtime
PM -0.27 W, udevd loop fixed. Core idle states: no measurable change.
Older breakdown:
ASPM -1.1 W, USB runtime PM -0.27 W (one idle port), display pipeline 0.7 W
when on, backlight up to 1.5 W, Wi-Fi about 0.25 W. Core idle states: no
change. Interconnects: 9 of 10 providers work (NVMe needs the new ECAM vote,
the multimedia one the display's paths);
saving not yet measured. Unused clocks: dropping clk_ignore_unused hangs early.

## What is on the USB stick

The live image (`images/live.nix`; runs from RAM). Its GRUB entries:

- `display` (`typec` tree: native display, ADSP, Type-C) and `known-good`
  (`thermal` tree): boots alternate between these two.
- `test` and `test-verbose` (`adsp` tree: battery/charging, but the stick
  drops off USB once the ADSP starts).
- `ssd` hands over to the SSD system's GRUB; `tools/boot-ssd-once.sh`
  selects it for one boot (grubenv `oneshot`), since the firmware ignores
  `BootNext`.

Every device tree is on the stick (`/boot/dtb`), so an entry can be pointed
at another one by hand.

## Installed system (internal SSD)

The author's own configuration (kept in a private repository, on top of the hardware module in `modules/dell-inspiron-14-3420`), installed with `tools/install-ssd.sh` (stages `format`,
`mount`, `build`, `install`, `efi`; `deploy` updates the running system).
Device tree `sc8180xp-dell-ssd.dtb` (native display, ADSP, Type-C, audio, NVMe x4 via ECAM). GNOME
(GDM, no autologin) on msm/freedreno.
Tailscale joins with SSH (state on the SSD, auth key in
`/var/lib/dell-tailscale/authkey`). Firmware boot order: USB, NixOS (SSD),
Windows; with the stick plugged in, reach the SSD with
`tools/boot-ssd-once.sh && tools/dell-reboot.sh ssd`, or pull the stick.

## Device trees (`usb-test/`), each layered on the previous

`usb` -> `usbc` -> `pcie` -> `wifi` -> `kbd` -> `gpu` -> `hw` (cpufreq, lid)
-> `bt` (SMMU pass-through helper; Bluetooth) -> `pmic` (RTC,
backlight) -> `thermal` (the live image's known-good tree; includes the
watchdog) -> `adsp-probe` -> `adsp` -> `audio-apr` -> `audio-dsp` ->
`audio-codec` -> `audio`.

The native display is a layer that goes on top of any of these: `dispcc`
-> `display` on `thermal`, `adsp-display` on `adsp`, `typec` (`adsp-display`
plus USB3 and DisplayPort on the Type-C ports), `typec-audio` (the same on
`audio`). `ssd`, the installed system's tree, is `typec-audio` with the
NVMe on the firmware-trained link, CPU idle states and bandwidth votes, the
PMIC ADCs, the touchscreen, the embedded controller, the microSD slot and eight
interconnect providers. `usb-test/default.nix` builds them all, with the
test trees that branch off (`wdt`, `pwrkey`, `usbss`, `btuart`, `btrails`,
`adsp-idle`, `adsp-cluster`) and the diagnostic variants of the first USB
tree.

## Local kernel patches (`linux/`, branch `dellimg`)

QSEECOM allow-list entry, msm dumb buffers sized for freedreno's row alignment, rpmhpd keeps boot votes with
`pd_ignore_unused`, firmware-SMMU pass-through helper, UCSI registration
retry, `qcom_wdt.early_enable`, eGPIO ownership for TLMM 155-174 (Bluetooth enable; upstream candidate). Embedded controller driver (`drivers/platform/arm64/dell-inspiron-3420-ec.c`). Speakers (2026-12-11): qcom-rpmh-regulator sends enable votes only to
VRM resources that cmd-db marks as on/off-only (aux class 2: here smpc8, ldoc1,
ldoc8, ldoe7, ldoe14, ldoe15); describing one of them as an ordinary regulator
stops the boot. soundwire-qcom resets the controller when the link does not
come back from a clock stop (WCD934x v1.3.0 master; upstream candidate).
Audio (2026-10-18, upstream candidates): wcd934x
mfd marks the MBHC ADC status/result registers volatile (jack classification
was impossible without it), the codec takes `us-euro-gpios` like wcd938x and
holds MCLK once per MBHC micbias enable (fixes a clk WARN on every unplug).
Debug aid: regmap debugfs writes enabled. Kernel config: `DRM_SIMPLEDRM=y`, `DMABUF_DEBUG=n`.

CPU memory bandwidth (2026-10-26): the CPUs vote DDR and L3 bandwidth per
frequency (OSM L3, LLCC enabled): single-core DRAM read 8.4 -> 14.9 GB/s.
CDSP boots as an opt-in layer (`usb-test/cdsp/`).

