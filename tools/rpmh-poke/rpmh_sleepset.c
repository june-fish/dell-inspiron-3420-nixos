// SPDX-License-Identifier: GPL-2.0-only
/*
 * rpmh_sleepset: override RPMh sleep/wake-set votes while entering s2idle
 * (bring-up aid for finding what keeps the SoC out of its sleep states).
 *
 *   insmod rpmh_sleepset.ko votes=cx.lvl:0:7,mx.lvl:0:7,lnbclka2+4:0:1
 *
 * Each entry is resource[+offset]:sleep:wake; the resource is a cmd-db name
 * or a raw address (0x...). The offset selects a register of the resource
 * (regulators and clock buffers: +4 is the enable register). While a suspend to idle is in progress,
 * every CPU that enters a power-down idle state rewrites these votes in the
 * RPMh driver's cache, just before rpmh-rsc (lower notifier priority) flushes
 * the cache to the sleep and wake TCS on the last CPU. A driver that wrote
 * its own sleep vote earlier in the suspend is thus overridden.
 */
#include <linux/cpu_pm.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/suspend.h>
#include <soc/qcom/cmd-db.h>
#include <soc/qcom/rpmh.h>
#include <soc/qcom/tcs.h>

#define MAX_VOTES 48

static char *votes = "";
module_param(votes, charp, 0444);
static char *dev = "18200000.rsc:power-controller";
module_param(dev, charp, 0444);
static unsigned long writes;
module_param(writes, ulong, 0444);

static struct { u32 addr, sleep, wake; } v[MAX_VOTES];
static int nv;
static struct device *d;

static int sleepset_cpu_pm(struct notifier_block *nb, unsigned long action,
			   void *p)
{
	struct tcs_cmd cmd = { };
	int i;

	if (action != CPU_PM_ENTER || pm_suspend_target_state != PM_SUSPEND_TO_IDLE)
		return NOTIFY_OK;

	for (i = 0; i < nv; i++) {
		cmd.addr = v[i].addr;
		cmd.data = v[i].sleep;
		rpmh_write_async(d, RPMH_SLEEP_STATE, &cmd, 1);
		cmd.data = v[i].wake;
		rpmh_write_async(d, RPMH_WAKE_ONLY_STATE, &cmd, 1);
	}
	writes++;
	return NOTIFY_OK;
}

static struct notifier_block sleepset_nb = {
	.notifier_call = sleepset_cpu_pm,
	.priority = 100,
};

static int __init sleepset_init(void)
{
	char *s, *tok, *buf;
	int ret = 0;

	buf = s = kstrdup(votes, GFP_KERNEL);
	if (!s)
		return -ENOMEM;
	while ((tok = strsep(&s, ",")) && nv < MAX_VOTES) {
		char *name = strsep(&tok, ":");
		char *sl = strsep(&tok, ":");
		char *offs = name;
		u32 off = 0;

		name = strsep(&offs, "+");
		if (offs && kstrtou32(offs, 0, &off)) {
			ret = -EINVAL;
			break;
		}

		if (!name || !*name)
			continue;
		if (!sl || !tok || kstrtou32(sl, 0, &v[nv].sleep) ||
		    kstrtou32(tok, 0, &v[nv].wake)) {
			ret = -EINVAL;
			break;
		}
		if (kstrtou32(name, 0, &v[nv].addr))
			v[nv].addr = cmd_db_read_addr(name);
		if (!v[nv].addr) {
			pr_err("rpmh_sleepset: no cmd-db resource '%s'\n", name);
			ret = -ENOENT;
			break;
		}
		v[nv].addr += off;
		pr_info("rpmh_sleepset: %s (0x%x): sleep %#x, wake %#x\n", name,
			v[nv].addr, v[nv].sleep, v[nv].wake);
		nv++;
	}
	kfree(buf);
	if (ret)
		return ret;
	d = bus_find_device_by_name(&platform_bus_type, NULL, dev);
	if (!d)
		return -ENODEV;
	return cpu_pm_register_notifier(&sleepset_nb);
}

static void __exit sleepset_exit(void)
{
	cpu_pm_unregister_notifier(&sleepset_nb);
	put_device(d);
}
module_init(sleepset_init);
module_exit(sleepset_exit);
MODULE_DESCRIPTION("override RPMh sleep/wake-set votes for s2idle (bring-up aid)");
MODULE_LICENSE("GPL");
