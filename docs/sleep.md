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

Measured over one night on battery before any of the changes below
(2026-12-12, 7.8 h, 65% to 28% of 35.4 Wh): **1.67 W asleep**, against
1.53 W awake and idle with the display off. s2idle as it stood saved
nothing: the application cores power down, but the SoC never reaches its
own sleep states. `qcom_stats` (the AOP's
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
   The kernel now releases that clamp in the sleep set: the sleep TCS
   carries `cx.lvl` 0 and `mx.lvl` 0, the wake TCS the top corner. (Four
   90 minute `drain.sh` runs on 2026-12-13 showed no difference between
   the release and the clamp put back with `rpmh_sleepset`: 0.85 and
   0.89 W against 0.89 W, every run the same four gauge percents between
   its ticks. The switch the kernel had for it, `rpmhpd.sleep_release`,
   is gone.)
5. **The NVMe link's bus votes were in the sleep set too** (interconnect tag
   0 on the ECAM host): DDR and bus BCMs stayed voted while asleep. They are
   tag 3 (active only) now, and every BCM vote in the sleep TCS is 0.

With all five in place a 36-minute lid-close sleep on battery entered the
cluster state 142 times (about four wakes a minute, from ADSP messages) and
resumed normally, but the three AOP counters were still 0.

Ruled out since (each tried with one or more 30 s cycles, counters still 0):

- **Boot-time rail votes that Linux never touches.** MMCX, EBI, LCX and LMX
  voted 0 in the sleep set as well (by hand, with `rpmh_sleepset`; wake
  vote = top corner): the cluster state is entered, nothing changes.
  The sleep TCS holds 16 commands and ten are bus (BCM) votes: a 17th makes
  the flush fail, and then the cluster state is never entered (it shows as
  `Rejected` in the cluster's `idle_states`).
- **The display's RSC** (`0xaf20000`): its TCS registers are empty; the
  firmware left no votes there.
- **The ADSP**: stopped (`echo stop > .../remoteproc0/state`), the SoC sits
  undisturbed for 10 s at a time, still no CX power-down.
- **The compute DSP**: booted (`usb-test/cdsp`), it sleeps by itself
  (`qcom_stats/cdsp`), no change.

- **Everything the apps DRV can vote, at once** (2026-12-14, 25 s cycles,
  `rpmh_sleepset`): the ADSP stopped, every ARC rail at 0 in the sleep set
  (`cx`, `mx`, `ebi`, `lcx`, `lmx`, `gfx`, `mss`, `mmcx`), the codec's clock
  buffer (`lnbclka2`) off, and a sleep vote of 0 on the fifteen BCMs that
  the interconnect driver does not know (MC1, MC2, SH1, SH4, SH5, SN5, SN6,
  SN7, SN10, SN12, SN13, CO1, IP0, ALC, NU0), so that every BCM but QUP0
  is 0. The cluster state is entered and the resume is healthy; the three
  counters stay 0. So no single vote of the Linux DRV and no combination of
  them is what holds CX up; the single-factor tests above were not hiding a
  second blocker.
  Leave **QUP0** alone: with a minimal wake vote on it the serial engines
  misbehave after the resume (Bluetooth UART timeouts, I2C errors, a flaky
  network), and with the ADSP stopped as well the cycle ended in a reset.
  The firmware's vote on QUP0 is in use (its interconnect provider is not
  enabled in this tree).

- **Found: the multimedia bus votes** (2026-12-22/24). The list of
  BCMs above missed MM0 and MM2: the interconnect driver knows them, but
  their provider (`mmss_noc`) was disabled in the installed tree, so Linux
  never wrote them and the firmware's vote for the display's bus clock
  (MM0) stayed in place asleep. The installed tree has the provider and
  the display's paths since (`usb-test/display/sc8180xp-dell-display-icc.dtsi`):
  the display driver's vote replaces the firmware's and goes to 0 when the
  display suspends. With that the `ddr` counter moves in every cycle, for
  nearly the whole sleep; `cxsd` and `aosd` still read 0.
  Overnight `drain.sh` series on battery, the same four runs each night
  (90 min, then three of 3 h, backlight 2, watchdog petted):

  | Night | Tree | 90 min | 3 h | 3 h | 3 h |
  |---|---|---|---|---|---|
  | 2026-12-22 | before (provider off) | 0.230 W | 0.233 W | 0.230 W | 0.224 W |
  | 2026-12-23 | provider and display paths | 0.198 W | 0.198 W | 0.195 W | 0.190 W |

  About 0.035 W (15 %) less, lower in every run. The `ddr` counter stayed
  0 the first night and accumulated about 99 % of each run the second.
  The gauge's whole-percent steps (see "Measuring sleep drain") mean each
  figure rests on the estimate of the awake energy around the ticks; an
  error of 10 % in that moves a figure by about 0.01 W, less than the
  difference. The second night also had the Bluetooth UART fix (kernel
  `dellimg-7.4-clean-v6`), which does not change what is on in sleep; the
  first night's last run lost its Bluetooth to that bug.

That the RSC really runs its sleep and wake sequence in OS-initiated mode is
shown indirectly: a wake-set vote that the AOP does not acknowledge (an LDO
voltage it refuses) stalls the wake-up until the watchdog resets the machine;
in platform-coordinated mode the same vote is simply never applied.

Left, most likely first:

- **The modem DSP and the sensor hub.** Windows boots four remote
  processors (ACPI `ADSP`, `CDSP`, `AMSS`, `SCSS`); Linux boots one or two.
  The no-modem image `qcmpss8180_nm.mbn` starts with a node after upstream's
  Flex 5G tree (memory at 0x8d800000) but dies with "fatal error without
  message" every 20 to 40 s: it wants its remote file system (ACPI `RFS0`;
  rmtfs, and probably tqftpserv and pd-mapper). It never reached its sleep
  state, so nothing is known yet about its votes. The sensor hub
  (`qcslpi8180.mbn`) has no node in upstream's sc8180x.dtsi; sm8150's is
  the model.
- **The other two DRVs of the apps RSC** (TrustZone and the hypervisor)
  cannot be inspected: reading `0x18210000` resets the machine.
- **AOP messages.** `qcom_aoss` debugfs (`prevent_cx_collapse` and
  friends) gets no answer ("ucore did not ack channel"), so whether this
  AOP defaults to keeping CX up could not be asked that way.

The drain did come down, though. `drain.sh 2400` on battery with all of the
above and the four extra rails released (watchdog in pet mode, so a wake
every 10 s on top of the ADSP's): 0.352 Wh over 1413 s asleep = **0.90 W**,
against 1.67 W before, with the AOP counters still at 0 and the cluster
state entered 236 times. **That figure is only a lower bound**: its "tick B"
came 1.2 s after the resume, which is the gauge catching up on the sleep,
not a new percent (the gauge's value is stale for a few seconds after a
resume). The sleep used somewhere between one and two percents, 0.9 to
1.8 W. `drain.sh` now waits `SETTLE` seconds (20) after the resume before
it takes the level, and reports both the tick-to-tick figure and the bounds
from the level at resume.

### What Linux itself leaves on in sleep

Traced with the `clk` and `regulator` events over one cycle (enabled
clocks and regulators before, minus what is switched off before s2idle is
entered):

- **The panel's 3.3 V supply** (`VREG_LCM_3V3`, TLMM 130) was
  `regulator-always-on` in the display tree, a bring-up choice: the panel
  logic stayed powered through every sleep. It is not any more
  (2026-12-15): panel-edp switches it off with the panel on the way into
  sleep and back on at resume, and the panel comes back from the power
  cycle. One 90 minute `drain.sh` run with the supply off measured
  **0.25 W asleep** (0.374 Wh over 5400 s, 2026-12-14), against 0.86 to
  0.97 W for the same run with it on (2026-12-13/14). The run was a single
  one started near full charge and a percent is about 0.35 Wh, so the
  figure is rough, but the whole tick-to-tick energy halved as well.
  Keeping the firmware framebuffer lit until msm takes over needed more
  than `regulator-boot-on`: the regulator core switches an unclaimed
  boot-on supply off 30 s after boot, and msm only loads at about 42 s (it
  waits for the GPU firmware), so the screen went dark in between. The
  display tree now declares the firmware framebuffer in `/chosen`
  (`simple-framebuffer` at 0x80600000) with the supply as `panel-supply`;
  simpledrm holds it from boot and lets go when msm removes it. Checked by
  eye on 2026-12-15: the screen stays lit through boot, and two cycles
  switched the supply off and on again.
  Separate and older: with msm kept from loading at all
  (`systemd.mask=dell-gpu-firmware.service`), the screen goes dark about
  30 s after boot with the supply still on and the backlight on, in the
  old tree (supply always-on) as well. Not found yet; something under the
  firmware's display pipeline is dropped then. It only matters on a
  system where the GPU firmware cannot be fetched.
- **The audio codec's clock** (`ln_bb_clk2`, four users, and the codec's
  `mclk`) and its 1.8 V supply stay on. The clock buffer keeps the crystal
  oscillator needed, so it would block XO shutdown once the rest allowed it.
- Every other clock Linux had enabled is off by then (`bi_tcxo` included:
  `xo.lvl` gets an active vote of 0). The USB controllers have no
  `wakeup-source`, so by the source dwc3 shuts their PHYs down (not checked
  on the rails); their LDOs are always-on
  rails without load.

Things that reset the machine and are not worth repeating: reading a clock
controller's whole `registers` file in regmap debugfs (`af00000`); an
active-state RPMh write the AOP does not acknowledge (a voltage on an LDO it
does not manage that way: `ldoa14`, `ldoa15`); reading the apps RSC's
DRV 1 registers.

### Finding out what the sleep set holds

`tools/suspend-test/sleep-stats.sh SECS [nowdt|pet|keep] TAG` runs one cycle
and logs the AOP counters, the cpuidle and cluster-state counters, and (from
ftrace) the interrupts that woke a core while in s2idle and every RPMh
command written to the sleep and wake TCS. `tools/rpmh-poke` has three more
bring-up modules: `rpmh_poke2` (one RPMh write in a chosen state set),
`rpmh_sleepset` (overrides sleep and wake votes just before the flush, so a
candidate vote can be tried without a kernel build) and `rsc_dump` (the apps
RSC's TCS contents). Try hand-made votes with the watchdog guard on, and
query a resource (`rpmh_poke2 val=4294967295`) before writing to it: only
addresses of the form 0x4xxxx are regulators the AOP manages.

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
