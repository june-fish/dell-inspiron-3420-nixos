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

## Sleep drain and the SoC sleep state (open)

Measured over one night on battery (2026-12-12, 7.8 h, 65% to 28% of
35.4 Wh): **1.67 W asleep**, against 1.53 W awake and idle with the display
off. s2idle as it stands saves nothing: the application cores power down,
but the SoC never reaches its own sleep states. `qcom_stats` (the AOP's
counters, `/sys/kernel/debug/qcom_stats/{aosd,cxsd,ddr}`) stays at 0 for
AOSS sleep, CX power-down and DDR.

What was found on the way there, in the order it matters:

1. **The whole-SoC idle state needs OS-initiated PSCI mode.** The ACPI
   `_LPI` tables give the composition: core C4 `0x40000004`, cluster D4
   `0x40`, system ("platform.DRIPS") `0xa300`, and a level ID `0x01000000`
   that belongs to OS-initiated requests. Upstream's `0x4100a344` is that
   sum. In platform-coordinated mode the firmware rejects it (cpuidle's
   `rejected` counter), and it accepts `0x4000a344` but then only powers the
   cores down: a wake-set vote on a spare LDO was never applied, so the RSC
   never went through its sleep and wake sequence.
2. **OS-initiated mode works**, and the earlier "hang" (a boot without any
   network device) had a plain cause: the tree's `/psci` node said
   `arm,psci-0.2`, `cpuidle-psci-domain` binds only to `arm,psci-1.0`, so the
   PSCI power domains had no provider and `apps_rsc`, a consumer of the
   cluster domain, never probed (no RPMh, no regulators). With
   `arm,psci-1.0` the tree boots normally ("CPUidle PSCI: Initialized CPU PM
   domain topology using OSI mode"), s2idle enters the deepest cluster state
   (`/sys/kernel/debug/pm_genpd/power-domain-cpu-cluster0/idle_states`), and
   wake by RTC, lid and ADSP messages works. The cluster states are entered
   in s2idle only: while the system runs, one core keeps the broadcast
   hrtimer (the tree has no memory-mapped timer) and stays out of
   local-timer-stop states.
3. **The PMIC interrupt goes through the PDC** (pin 1 = GIC SPI 481), so that
   the RTC alarm and the power key can wake the SoC once it does sleep.
4. **`pd_ignore_unused` kept CX and MX at their top corner in the sleep set.**
   The kernel now releases that clamp in the sleep set
   (`rpmhpd.sleep_release`, on by default): the sleep TCS carries `cx.lvl` 0
   and `mx.lvl` 0, the wake TCS the top corner.
5. **The NVMe link's bus votes were in the sleep set too** (interconnect tag
   0 on the ECAM host): DDR and bus BCMs stayed voted while asleep. They are
   tag 3 (active only) now, and every BCM vote in the sleep TCS is 0.

With all five in place a 36-minute lid-close sleep on battery entered the
cluster state 142 times (about four wakes a minute, from ADSP messages) and
resumed normally, but the three AOP counters were still 0, and the drain was
not better (4 gauge percent in 0.59 h, i.e. 1.7 to 2.9 W; too coarse to say
more). So something outside the application processor's own votes still
holds the SoC up. Not yet tested, most likely first:

- The other remote processors. Windows boots the compute DSP, the modem DSP
  (`qcmpss8180_nm.mbn`, the no-modem image, on this Wi-Fi-only machine) and
  the sensor hub; Linux boots only the ADSP. A subsystem that never ran may
  never drop the votes the boot firmware made for it. The CDSP layer
  (`usb-test/cdsp`) boots; a modem node after upstream's Flex 5G tree is
  the same recipe.
- The display's own RSC (`0xaf20000`), which the firmware's display driver
  used and nothing in Linux touches.
- `clk_ignore_unused`: clocks left running hold nothing in RPMh by
  themselves, but XO is released by Linux only as an active vote at suspend.

Do not read a clock controller's whole `registers` file in regmap debugfs to
look at one register: reading all of `af00000.clock-controller` reset the
machine.

### Finding out what the sleep set holds

`tools/suspend-test/sleep-stats.sh SECS [nowdt|pet|keep] TAG` runs one cycle
and logs the AOP counters, the cpuidle and cluster-state counters, and (from
ftrace) the interrupts that woke a core while in s2idle and every RPMh
command written to the sleep and wake TCS. `tools/rpmh-poke` has three more
bring-up modules: `rpmh_poke2` (one RPMh write in a chosen state set),
`rpmh_sleepset` (overrides sleep and wake votes just before the flush, so a
candidate vote can be tried without a kernel build) and `rsc_dump` (the apps
RSC's TCS contents). Try hand-made votes with the watchdog guard on: the
same LDO probe on the OS-initiated tree (sleep 1800 mV, wake 1808 mV on
LDO12A) ended in a watchdog reset 20 s into the sleep, cause not established.
So whether the RSC really runs its sleep and wake sequence in OS-initiated
mode is still unproven; a probe on a resource that cannot hurt is needed.

## The watchdog and sleep

`qcom_wdt.keep_running_in_suspend=Y` keeps the hardware watchdog counting in
sleep, so a hang resets the machine; only sleeps shorter than its timeout
survive. `qcom_wdt.suspend_pet_s=N` lets the bark interrupt pet it for up to
N seconds of sleep without waking the system (tested: a 60 s sleep, "petted
6 times in sleep").

Leaving `keep_running_in_suspend` set is a trap: on 2026-12-12 a test script
failed to write `N` back at its end, and the next lid-close suspend was reset
by the watchdog about 20 s in. It looked like a crash on suspend entry
"within 2 s" because after a reset the clock restarts from the last saved
time until the RTC driver loads; by the RTC it was 45 s. The scripts now
disarm in an exit trap and check the result.

## Tools (tools/suspend-test)

- `sleep-health.sh`: one-line-per-item device state.
- `sleep-cycle.sh N SECS [wdt|nowdt]`: N cycles with an RTC wake, health
  before/after, slow or failing callbacks; `VIA=logind` for the logind path.
  Log in /var/log/dell-sleep.log. Run it detached (`systemd-run`).
- `drain.sh SECS`: battery drain in sleep (see below).
- `idle-pw.sh SECS [dpms-off]`: mean awake power for comparison.
- `sleep-stats.sh SECS [nowdt|pet|keep] TAG`: one cycle with the SoC sleep
  statistics (see above).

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
