// SPDX-License-Identifier: GPL-2.0-only
/*
 * rpmh_poke2: one-shot RPMh write in a chosen state set (bring-up aid).
 *
 *   insmod rpmh_poke2.ko res=cx.lvl off=0 val=0 state=0
 *
 * state: 0 sleep set, 1 wake set, 2 active (waits for the ACK). Sleep and
 * wake votes are cached by the RPMh driver and written to the sleep/wake TCS
 * when the last CPU goes idle. Always fails to load, so it can be run again.
 */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <soc/qcom/cmd-db.h>
#include <soc/qcom/rpmh.h>
#include <soc/qcom/tcs.h>

static char *res = "";
module_param(res, charp, 0);
static char *dev = "18200000.rsc:power-controller";
module_param(dev, charp, 0);
static unsigned int off;
module_param(off, uint, 0);
static unsigned int val;
module_param(val, uint, 0);
static unsigned int state = 2;
module_param(state, uint, 0);

static int __init rpmh_poke_init(void)
{
	struct tcs_cmd cmd = { };
	struct device *d;
	size_t len = 0;
	const u8 *aux;
	u32 addr;
	int ret;

	if (state > 2)
		return -EINVAL;
	addr = cmd_db_read_addr(res);
	if (!addr) {
		pr_err("rpmh_poke2: no cmd-db resource '%s'\n", res);
		return -ENOENT;
	}
	aux = cmd_db_read_aux_data(res, &len);
	if (state == 2 && val == ~0U) {	/* query only */
		pr_info("rpmh_poke2: %s addr 0x%x aux %*ph\n", res, addr,
			(int)(IS_ERR_OR_NULL(aux) ? 0 : len), aux);
		return -ECANCELED;
	}
	d = bus_find_device_by_name(&platform_bus_type, NULL, dev);
	if (!d) {
		pr_err("rpmh_poke2: no device '%s'\n", dev);
		return -ENODEV;
	}
	cmd.addr = addr + off;
	cmd.data = val;
	cmd.wait = state == 2;
	ret = rpmh_write(d, state, &cmd, 1);
	pr_info("rpmh_poke2: %s addr 0x%x aux %*ph: state %u write 0x%x = %u: %d\n",
		res, addr, (int)(IS_ERR_OR_NULL(aux) ? 0 : len), aux, state,
		cmd.addr, val, ret);
	put_device(d);
	return -ECANCELED;
}
module_init(rpmh_poke_init);
MODULE_DESCRIPTION("one-shot RPMh write in a chosen state set (bring-up aid)");
MODULE_LICENSE("GPL");
