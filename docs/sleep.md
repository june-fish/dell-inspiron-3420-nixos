# System sleep (s2idle): state, measurements, tools

The only sleep state is s2idle (`SuspendState=freeze`; the firmware has no
PSCI SYSTEM_SUSPEND). Lid close suspends on battery only (host config).

## Resume reliability (2026-12-12, undocked, on battery, kernel 7.4-rc6)

13 of 13 cycles (15 s RTC wake), both through `systemd-suspend.service`
directly and through logind (`systemctl suspend`, which also sends
PrepareForSleep to NetworkManager/GNOME). After every cycle:

- display (eDP) back on, I2C HID keyboard, touchpad and touchscreen bound,
  input devices all present;
- Wi-Fi (ath11k) reassociates about 3 s after the kernel resume;
- Bluetooth (hci_qca, powered on for the test): still powered, scanning
  finds devices;
- USB buses and the webcam back, battery and charger supplies reporting;
- audio card present, playback (MultiMedia1) and capture (MultiMedia2)
  open and run; the SoundWire amplifiers' attach state unchanged by the cycle;
- no device callback errors, `suspend_stats` failures 0.

Every wake came from the RTC alarm (IRQ 76, pm8xxx_rtc_alarm). Wake sources
enabled: power key, RTC, lid (gpio-keys), ADSP remoteproc, MHI (Wi-Fi),
thermal sensors. Keyboard and touchpad are not wake sources (no
`wakeup-source` in the device tree): wake with the lid or the power key.

Harmless messages on every cycle:

- `failed to announce new service` / `failed while handling packet from
  7:-2`: the QRTR name server, when the Wi-Fi firmware (node 7) comes back
  after ath11k's suspend power-down.
- `Direct firmware load for wNN failed`: the firmware cache retrying names
  that a debugfs register-write tool fed to the SoundWire devices'
  `firmware_file`; only after that tool has been used, gone after a reboot.

Not tested here: lid close/open (needs hands), docked sleep with a DP
monitor (2026-10-23: works with `core.sleep_keep_on=mdss_gdsc`).

## Resume latency

Wake interrupt to `PM: suspend exit` is about 1.9 s; entering takes about
0.7 s. Where it goes (pm_print_times and power:device_pm_callback trace):

| phase | time | main cost |
|---|---|---|
| suspend (devices) | 0.10 s | |
| suspend_late | 0.20 s | ath11k 0.19 s (powers the Wi-Fi chip down) |
| resume_noirq | 0.31 s | qcom-pcie 1c00000 (Wi-Fi link) 0.31 s |
| resume_early | 0.62 s | ath11k 0.61 s (MHI power-up, firmware boot) |
| resume | 0.27 s | i2c_hid 0-0034 0.18 s, webcam 0.10 s, ath11k 0.18 s |
| complete | 0.65 s | msm_dpu 0.65 s (eDP panel power-up and link training) |

Wi-Fi is about 1.3 s of it; the panel power-up is the rest.

## CPU state in sleep

All eight cores enter their PSCI core power-down state once per sleep
(cpuidle `s2idle/usage`; the `s2idle/time` counters stay near zero because
sched_clock stops while timekeeping is suspended). The cluster, CX/MX and
DDR stay up: cluster states are rejected by the firmware in
platform-coordinated PSCI mode, and the OS-initiated tree hung (STATUS.md,
Power). So s2idle is "everything suspended, CPUs power-collapsed", without
AOSS sleep.

## Tools (tools/suspend-test)

- `sleep-health.sh`: one-line-per-item device state.
- `sleep-cycle.sh N SECS [wdt|nowdt]`: N cycles with an RTC wake, health
  before/after, slow or failing callbacks; `VIA=logind` for the logind path.
  Log in /var/log/dell-sleep.log. Run it detached (`systemd-run`).
- `drain.sh SECS`: battery drain in sleep (see below).
- `idle-pw.sh SECS [dpms-off]`: mean awake power for comparison.

Watchdog: `qcom_wdt.keep_running_in_suspend=Y` keeps the hardware watchdog
counting in sleep, so a hang resets the machine, but only sleeps under its
32 s maximum survive. The kernel's `qcom_wdt.suspend_pet_s=N` (sleep branch)
lets the bark interrupt pet it without waking the system for up to N seconds
of sleep, so long unattended sleeps are guarded too: a hang with interrupts
off still resets within 20 s, a sleep that never wakes resets after N s.

## Measuring sleep drain

The gauge (ADSP battmgr) reports whole percents: `energy_now` is
`capacity` x `energy_full`, steps of about 354 mWh. `drain.sh` therefore
waits for a percent tick, suspends at once, and after resume integrates
`power_now` until the next tick; sleep energy = energy between the ticks
minus the awake parts, sleep time = CLOCK_BOOTTIME - CLOCK_MONOTONIC.
On battery only (no input power sensor). Do not log in over SSH while it
runs (each login adds load to the awake part).

Awake reference, 2026-12-12: 1.53 W idle with the display off (mutter power
save), GNOME session logged in, Wi-Fi up.
