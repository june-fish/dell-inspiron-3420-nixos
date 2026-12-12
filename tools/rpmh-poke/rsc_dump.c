// SPDX-License-Identifier: GPL-2.0-only
/* rsc_dump: print the apps RSC (DRV2) TCS registers, then refuse to load. */
#include <linux/io.h>
#include <linux/module.h>

static int __init rsc_dump_init(void)
{
	static const char * const name[] = { "active0", "active1", "sleep", "wake" };
	void __iomem *m = ioremap(0x18220000, 0x10000);
	int t, c;

	if (!m)
		return -ENOMEM;
	pr_info("rsc_dump: id %#x ctl hi %#x lo %#x\n", readl(m), readl(m + 0x38), readl(m + 0x40));
	for (t = 0; t < 4; t++) {
		void __iomem *b = m + 0xd00 + 672 * t;

		pr_info("rsc_dump: %s: status %#x cmd_enable %#x\n", name[t],
			readl(b + 0x18), readl(b + 0x1c));
		for (c = 0; c < 16; c++) {
			void __iomem *o = b + 20 * c;

			if (readl(o + 0x34))
				pr_info("rsc_dump:   cmd%d msgid %#x addr %#x data %#x status %#x\n",
					c, readl(o + 0x30), readl(o + 0x34), readl(o + 0x38), readl(o + 0x3c));
		}
	}
	iounmap(m);
	return -ECANCELED;
}
module_init(rsc_dump_init);
MODULE_DESCRIPTION("dump the apps RSC TCS registers (bring-up aid)");
MODULE_LICENSE("GPL");
