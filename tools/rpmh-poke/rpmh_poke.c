// SPDX-License-Identifier: GPL-2.0-only
/*
 * rpmh_poke: one-shot RPMh write from a running system (bring-up aid).
 *
 *   insmod rpmh_poke.ko res=ldoe14 off=4 val=1 [dev=18200000.rsc:regulators-2]
 *
 * Sends one active-state command to cmd-db resource `res` at register offset
 * `off` (VRM: 0 voltage in mV, 4 enable, 8 mode) and waits for the ACK.
 * Always fails to load, so it can be run again.
 *
 * Careful: a command the AOP does not acknowledge leaves a TCS busy.
 */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <soc/qcom/cmd-db.h>
#include <soc/qcom/rpmh.h>
#include <soc/qcom/tcs.h>

static char *res = "";
module_param(res, charp, 0);
static char *dev = "18200000.rsc:regulators-2";
module_param(dev, charp, 0);
static unsigned int off = 4;
module_param(off, uint, 0);
static unsigned int val;
module_param(val, uint, 0);
static bool async;
module_param(async, bool, 0);

static int __init rpmh_poke_init(void)
{
	struct tcs_cmd cmd = { };
	struct device *d;
	size_t len = 0;
	const u8 *aux;
	u32 addr;
	int ret;

	addr = cmd_db_read_addr(res);
	if (!addr) {
		pr_err("rpmh_poke: no cmd-db resource '%s'\n", res);
		return -ENOENT;
	}
	aux = cmd_db_read_aux_data(res, &len);
	d = bus_find_device_by_name(&platform_bus_type, NULL, dev);
	if (!d) {
		pr_err("rpmh_poke: no device '%s'\n", dev);
		return -ENODEV;
	}
	cmd.addr = addr + off;
	cmd.data = val;
	cmd.wait = !async;
	pr_info("rpmh_poke: %s addr 0x%x aux %*ph: write 0x%x = %u (%s)\n", res,
		addr, (int)(IS_ERR_OR_NULL(aux) ? 0 : len), aux, cmd.addr, val,
		async ? "async" : "wait for ack");
	if (async)
		ret = rpmh_write_async(d, RPMH_ACTIVE_ONLY_STATE, &cmd, 1);
	else
		ret = rpmh_write(d, RPMH_ACTIVE_ONLY_STATE, &cmd, 1);
	pr_info("rpmh_poke: result %d\n", ret);
	put_device(d);
	return -ECANCELED;
}
module_init(rpmh_poke_init);
MODULE_DESCRIPTION("one-shot RPMh write (bring-up aid)");
MODULE_LICENSE("GPL");
