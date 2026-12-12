// SPDX-License-Identifier: GPL-2.0-only
/* One-shot regmap access on a SLIMbus device: read (and optionally write)
 * registers at load time, log them, then refuse to stay loaded. */
#include <linux/module.h>
#include <linux/regmap.h>
#include <linux/slimbus.h>
#include <linux/device.h>

static char *devname = "217:250:1:0";
static uint reg;
static uint val;
static uint mask = 0xff;
static uint count = 1;
static bool write;
static bool bypass;
module_param(bypass, bool, 0);
module_param(devname, charp, 0);
module_param(reg, uint, 0);
module_param(val, uint, 0);
module_param(mask, uint, 0);
module_param(count, uint, 0);
module_param(write, bool, 0);

static int __init regpoke_init(void)
{
	struct device *dev;
	struct regmap *map;
	unsigned int v, i;
	int ret;

	dev = bus_find_device_by_name(&slimbus_bus, NULL, devname);
	if (!dev) {
		pr_err("regpoke: no device %s\n", devname);
		return -ENODEV;
	}
	map = dev_get_regmap(dev, NULL);
	if (!map) {
		pr_err("regpoke: %s has no regmap\n", devname);
		put_device(dev);
		return -ENODEV;
	}
	if (bypass)
		regcache_cache_bypass(map, true);
	if (write) {
		ret = regmap_read(map, reg, &v);
		ret = regmap_update_bits(map, reg, mask, val);
		pr_info("regpoke: %s %#x: was %#x, update mask %#x val %#x -> ret %d\n",
			devname, reg, v, mask, val, ret);
	}
	for (i = 0; i < count; i++) {
		ret = regmap_read(map, reg + i, &v);
		pr_info("regpoke: %s %#x = %#x (ret %d)\n", devname, reg + i, v, ret);
	}
	if (bypass)
		regcache_cache_bypass(map, false);
	put_device(dev);
	return -EAGAIN;	/* done; don't stay loaded */
}
module_init(regpoke_init);
MODULE_LICENSE("GPL");
