// SPDX-License-Identifier: GPL-2.0-only
/* Bring-up aid: read TLMM pins and change their pull from userspace
 * (pinctrl-msm's gpiochip has no set_config, so libgpiod's --bias does
 * nothing, and STRICT_DEVMEM hides the claimed TLMM region from /dev/mem).
 *
 *   echo "46"      > /sys/module/tlmm_poke/parameters/get    (log CTL/IO)
 *   echo "46 3"    > /sys/module/tlmm_poke/parameters/pull   (0 none, 1 down, 2 keeper, 3 up)
 *   echo "43 44 45 46" > /sys/module/tlmm_poke/parameters/classify
 *       per pin: read with pull-up and with pull-down, restore the pull,
 *       log HIGH (driven high), low (driven low) or float.
 *
 *   echo "45 0"    > .../contend   drive the pin (2 mA, GPIO) to the value for
 *       2 ms and log what the pad reads: a resistor loses, a driver does not.
 *   echo 3000      > .../watch     log every change on pins 43-46 for N ms.
 *   echo "45 43 01 03 0c 00" > .../bitbang
 *       bit-bang the hex bytes at 115200 8N1 on the first pin (idle high),
 *       hold the second pin low meanwhile (flow control; 0 = none), then
 *       log every change on pins 43-46 for 30 ms. Interrupts are off on
 *       this CPU for the duration.
 *
 *   echo 170       > .../tiles     READ-ONLY: log CTL/IO of that pin number in
 *       all three tiles (west, east, south), any pin 0-189. Shows in which
 *       tile a pin really lives (the others read as zero).
 *
 *   echo 1         > .../egpio170  set (1) or clear (0) bit 12 of gpio170's CTL
 *       (south tile). Bit 11 reads as set on gpio169-174: on newer TLMMs
 *       these are "eGPIO present" / "eGPIO enable", where enable = 1 hands
 *       the pad to the application processor. Firmware leaves it set on
 *       WLAN_EN (169) and clear on BT_EN (170).
 *
 * Writes: only pins in the allow-list below (the Bluetooth UART, sc8180x east tile)
 * are accepted, so a typo cannot reach WLAN_EN (169) or anything else.
 */
#include <linux/module.h>
#include <linux/io.h>
#include <linux/delay.h>
#include <linux/ktime.h>
#include <linux/slab.h>
#include <linux/irqflags.h>

#define EAST_BASE	0x03500000
#define REG_SIZE	0x1000

static void __iomem *east;

static bool pin_ok(unsigned int pin)
{
	return pin >= 43 && pin <= 46;
}

static u32 rd_ctl(unsigned int pin) { return readl(east + REG_SIZE * pin); }
static u32 rd_io(unsigned int pin) { return readl(east + REG_SIZE * pin + 4); }

static void set_pull(unsigned int pin, u32 pull)
{
	u32 v = rd_ctl(pin);

	writel((v & ~3u) | (pull & 3), east + REG_SIZE * pin);
}

static int get_set(const char *val, const struct kernel_param *kp)
{
	unsigned int pin;

	if (kstrtouint(strim((char *)val), 0, &pin) || !pin_ok(pin))
		return -EINVAL;
	pr_info("tlmm_poke: gpio%u ctl %#x (pull %u func %u oe %u) in %u\n", pin,
		rd_ctl(pin), rd_ctl(pin) & 3, (rd_ctl(pin) >> 2) & 0xf,
		(rd_ctl(pin) >> 9) & 1, rd_io(pin) & 1);
	return 0;
}

static int pull_set(const char *val, const struct kernel_param *kp)
{
	unsigned int pin, pull;

	if (sscanf(val, "%u %u", &pin, &pull) != 2 || !pin_ok(pin) || pull > 3)
		return -EINVAL;
	set_pull(pin, pull);
	pr_info("tlmm_poke: gpio%u pull %u, in %u\n", pin, pull, rd_io(pin) & 1);
	return 0;
}

static int classify_set(const char *val, const struct kernel_param *kp)
{
	char buf[64], *s = buf, *tok;
	char out[128] = "";
	unsigned int pin;

	strscpy(buf, val, sizeof(buf));
	while ((tok = strsep(&s, " \n")) != NULL) {
		u32 old, up, down;

		if (!*tok)
			continue;
		if (kstrtouint(tok, 0, &pin) || !pin_ok(pin))
			return -EINVAL;
		old = rd_ctl(pin) & 3;
		set_pull(pin, 3);
		usleep_range(2000, 3000);
		up = rd_io(pin) & 1;
		set_pull(pin, 1);
		usleep_range(2000, 3000);
		down = rd_io(pin) & 1;
		set_pull(pin, old);
		snprintf(out + strlen(out), sizeof(out) - strlen(out), " %u=%s", pin,
			 up && down ? "HIGH" : !up && !down ? "low" :
			 up && !down ? "float" : "odd");
	}
	pr_info("tlmm_poke: classify:%s\n", out);
	return 0;
}

static u32 snap(void)
{
	return (rd_io(43) & 1) | (rd_io(44) & 1) << 1 | (rd_io(45) & 1) << 2 |
	       (rd_io(46) & 1) << 3;
}

/* GPIO function, 2 mA, output enabled, no pull; returns the old CTL. */
static u32 make_output(unsigned int pin, int val)
{
	u32 old = rd_ctl(pin);

	writel(val ? 2 : 0, east + REG_SIZE * pin + 4);
	writel(BIT(9), east + REG_SIZE * pin);
	return old;
}

static void set_out(unsigned int pin, int val)
{
	writel(val ? 2 : 0, east + REG_SIZE * pin + 4);
}

static int contend_set(const char *val, const struct kernel_param *kp)
{
	unsigned int pin, v;
	u32 old, before, during, after;

	if (sscanf(val, "%u %u", &pin, &v) != 2 || !pin_ok(pin) || v > 1)
		return -EINVAL;
	before = rd_io(pin) & 1;
	old = make_output(pin, v);
	usleep_range(2000, 3000);
	during = rd_io(pin) & 1;
	writel(old, east + REG_SIZE * pin);
	usleep_range(2000, 3000);
	after = rd_io(pin) & 1;
	pr_info("tlmm_poke: contend gpio%u: before %u, driving %u reads %u (%s), after %u\n",
		pin, before, v, during, during == v ? "follows us" : "HELD by a driver", after);
	return 0;
}

#define MAXTR 400
struct tr { u32 us; u32 mask; };

static void log_tr(const char *what, struct tr *t, int n)
{
	int i;

	pr_info("tlmm_poke: %s: %d changes (us:43,44,45,46)\n", what, n);
	for (i = 0; i < n; i++)
		pr_info("tlmm_poke:  %7u: %u%u%u%u\n", t[i].us, t[i].mask & 1,
			(t[i].mask >> 1) & 1, (t[i].mask >> 2) & 1, (t[i].mask >> 3) & 1);
}

static int watch_set(const char *val, const struct kernel_param *kp)
{
	unsigned int ms;
	struct tr *t;
	u64 start, now;
	u32 last, cur;
	int n = 0;

	if (kstrtouint(strim((char *)val), 0, &ms) || ms > 20000)
		return -EINVAL;
	t = kcalloc(MAXTR, sizeof(*t), GFP_KERNEL);
	if (!t)
		return -ENOMEM;
	start = ktime_get_ns();
	last = snap();
	t[n].us = 0; t[n++].mask = last;
	do {
		now = ktime_get_ns();
		cur = snap();
		if (cur != last && n < MAXTR) {
			t[n].us = (u32)((now - start) / 1000);
			t[n++].mask = cur;
			last = cur;
		}
		cond_resched();
	} while (now - start < (u64)ms * 1000000);
	log_tr("watch", t, n);
	kfree(t);
	return 0;
}

static void wait_until(u64 t)
{
	while (ktime_get_ns() < t)
		cpu_relax();
}

static int bitbang_set(const char *val, const struct kernel_param *kp)
{
	unsigned int tx, cts, b[16], nb, i, bit;
	const u64 bit_ns = 8681;	/* 115200 baud */
	u32 old_tx, old_cts = 0, last, cur;
	unsigned long flags;
	struct tr *t;
	u64 start, now, edge;
	int n = 0;

	nb = sscanf(val, "%u %u %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x", &tx, &cts,
		    &b[0], &b[1], &b[2], &b[3], &b[4], &b[5], &b[6], &b[7],
		    &b[8], &b[9], &b[10], &b[11], &b[12], &b[13], &b[14], &b[15]);
	if (nb < 3 || !pin_ok(tx) || (cts && !pin_ok(cts)) || cts == tx)
		return -EINVAL;
	nb -= 2;
	t = kcalloc(MAXTR, sizeof(*t), GFP_KERNEL);
	if (!t)
		return -ENOMEM;

	old_tx = make_output(tx, 1);
	if (cts)
		old_cts = make_output(cts, 0);
	msleep(20);

	local_irq_save(flags);
	start = ktime_get_ns();
	last = snap();
	t[n].us = 0; t[n++].mask = last;
	edge = start + 50000;
	for (i = 0; i < nb; i++) {
		wait_until(edge);
		set_out(tx, 0);			/* start bit */
		edge += bit_ns;
		for (bit = 0; bit < 8; bit++) {
			wait_until(edge);
			set_out(tx, (b[i] >> bit) & 1);
			edge += bit_ns;
		}
		wait_until(edge);
		set_out(tx, 1);			/* stop bit */
		edge += bit_ns;
	}
	wait_until(edge);
	/* our own TX edges are not recorded: start the record here */
	last = snap();
	t[n].us = (u32)((ktime_get_ns() - start) / 1000); t[n++].mask = last;
	do {
		now = ktime_get_ns();
		cur = snap();
		if (cur != last && n < MAXTR) {
			t[n].us = (u32)((now - start) / 1000);
			t[n++].mask = cur;
			last = cur;
		}
	} while (now - start < 30000000ULL);
	local_irq_restore(flags);

	writel(old_tx, east + REG_SIZE * tx);
	if (cts)
		writel(old_cts, east + REG_SIZE * cts);
	pr_info("tlmm_poke: bitbang tx gpio%u cts gpio%u, %u bytes\n", tx, cts, nb);
	log_tr("bitbang", t, n);
	kfree(t);
	return 0;
}

static const struct kernel_param_ops contend_ops = { .set = contend_set };
static const struct kernel_param_ops watch_ops = { .set = watch_set };
static const struct kernel_param_ops bitbang_ops = { .set = bitbang_set };
module_param_cb(contend, &contend_ops, NULL, 0200);
module_param_cb(watch, &watch_ops, NULL, 0200);
module_param_cb(bitbang, &bitbang_ops, NULL, 0200);

static int tiles_set(const char *val, const struct kernel_param *kp)
{
	static const struct { const char *name; phys_addr_t base; } tile[] = {
		{ "west", 0x03100000 }, { "east", 0x03500000 }, { "south", 0x03d00000 },
	};
	unsigned int pin, i;

	if (kstrtouint(strim((char *)val), 0, &pin) || pin > 189)
		return -EINVAL;
	for (i = 0; i < ARRAY_SIZE(tile); i++) {
		void __iomem *r = ioremap(tile[i].base + REG_SIZE * pin, 0x10);
		u32 ctl, io;

		if (!r)
			return -ENOMEM;
		ctl = readl(r);
		io = readl(r + 4);
		iounmap(r);
		pr_info("tlmm_poke: gpio%u %-5s ctl %#05x (pull %u func %u drv %u oe %u) io %#x (in %u out %u)\n",
			pin, tile[i].name, ctl, ctl & 3, (ctl >> 2) & 0xf, (ctl >> 6) & 7,
			(ctl >> 9) & 1, io, io & 1, (io >> 1) & 1);
	}
	return 0;
}
static int egpio170_set(const char *val, const struct kernel_param *kp)
{
	void __iomem *r;
	unsigned int on;
	u32 before, after;

	if (kstrtouint(strim((char *)val), 0, &on) || on > 1)
		return -EINVAL;
	r = ioremap(0x03d00000 + REG_SIZE * 170, 0x10);
	if (!r)
		return -ENOMEM;
	before = readl(r);
	writel(on ? before | BIT(12) : before & ~BIT(12), r);
	after = readl(r);
	pr_info("tlmm_poke: gpio170 ctl %#x -> %#x, io %#x\n", before, after, readl(r + 4));
	iounmap(r);
	return 0;
}
static const struct kernel_param_ops egpio170_ops = { .set = egpio170_set };
module_param_cb(egpio170, &egpio170_ops, NULL, 0200);

static const struct kernel_param_ops tiles_ops = { .set = tiles_set };
module_param_cb(tiles, &tiles_ops, NULL, 0200);

static const struct kernel_param_ops get_ops = { .set = get_set };
static const struct kernel_param_ops pull_ops = { .set = pull_set };
static const struct kernel_param_ops classify_ops = { .set = classify_set };
module_param_cb(get, &get_ops, NULL, 0200);
module_param_cb(pull, &pull_ops, NULL, 0200);
module_param_cb(classify, &classify_ops, NULL, 0200);

static int __init tlmm_poke_init(void)
{
	east = ioremap(EAST_BASE + REG_SIZE * 43, REG_SIZE * 4);
	if (!east)
		return -ENOMEM;
	east -= REG_SIZE * 43;
	return 0;
}

static void __exit tlmm_poke_exit(void)
{
	iounmap(east + REG_SIZE * 43);
}
module_init(tlmm_poke_init);
module_exit(tlmm_poke_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sc8180x TLMM pull/readback for the Bluetooth UART pins (bring-up aid)");
