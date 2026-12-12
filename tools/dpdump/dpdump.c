// SPDX-License-Identifier: GPL-2.0-only
/* One-shot register dump of a DP controller block: ioremap BASE, log the
 * words at the offsets in OFFS, then refuse to stay loaded. Load only while
 * the controller's clocks are on (a frame being scanned out), or the reads
 * fault. */
#include <linux/module.h>
#include <linux/io.h>

static ulong base = 0x0ae9a400;	/* eDP "p0/link" block on sc8180x */
static uint offs[32] = { 0x0, 0x4, 0x8, 0x2c, 0x40, 0x100, 0x110, 0x228, 0x22c, 0x24c };
static int noffs = 10;
module_param(base, ulong, 0);
module_param_array(offs, uint, &noffs, 0);

static int __init dpdump_init(void)
{
	void __iomem *p;
	int i;

	p = ioremap(base, 0x1000);
	if (!p)
		return -ENOMEM;
	for (i = 0; i < noffs; i++)
		pr_info("dpdump: %#lx+%#05x = %#010x\n", base, offs[i], readl(p + offs[i]));
	iounmap(p);
	return -EAGAIN;	/* done; don't stay loaded */
}
module_init(dpdump_init);
MODULE_LICENSE("GPL");
