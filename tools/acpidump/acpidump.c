// SPDX-License-Identifier: GPL-2.0-only
/*
 * Copy the firmware's ACPI tables out on a system booted with acpi=off.
 *
 * The Dell boots from a device tree, so Linux never parses ACPI and
 * /sys/firmware/acpi/tables does not exist, but the UEFI firmware still
 * leaves the tables in memory (EFI systab: ACPI20=0xffffd000). STRICT_DEVMEM
 * keeps that RAM away from /dev/mem. This module walks RSDP -> XSDT (plus the
 * FADT's DSDT), copies every table and exposes it read-only as
 * /sys/kernel/debug/acpidump/<SIG>[-N]. Nothing is written to firmware memory.
 *
 *	insmod acpidump.ko [rsdp=0x...]
 *	cp /sys/kernel/debug/acpidump/DSDT DSDT.dat && iasl -d DSDT.dat
 *	rmmod acpidump
 */
#include <linux/debugfs.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/slab.h>
#include <linux/string.h>

static ulong rsdp = 0xffffd000;
module_param(rsdp, ulong, 0444);
MODULE_PARM_DESC(rsdp, "Physical address of the ACPI 2.0 RSDP (EFI systab ACPI20)");

#define MAX_TABLES	64
#define MAX_TABLE_LEN	(8 << 20)

struct hdr {			/* standard ACPI table header */
	char sig[4];
	u32 len;
	u8 rev, csum;
	char oem[6], oem_table[8];
	u32 oem_rev;
	char creator[4];
	u32 creator_rev;
} __packed;

static struct dentry *dir;
static struct debugfs_blob_wrapper blobs[MAX_TABLES];
static int nblobs;

static bool sig_ok(const char *s)
{
	int i;

	for (i = 0; i < 4; i++)
		if (s[i] < 0x20 || s[i] > 0x7e)
			return false;
	return true;
}

/* Copy one table at @pa; returns the copy's header or NULL. */
static const struct hdr *grab(u64 pa)
{
	struct debugfs_blob_wrapper *b;
	char name[12];
	struct hdr *h;
	void *p;
	u32 len;
	int i, n = 0;

	if (!pa || nblobs >= MAX_TABLES)
		return NULL;
	h = memremap(pa, sizeof(*h), MEMREMAP_WB);
	if (!h)
		return NULL;
	len = h->len;
	if (!sig_ok(h->sig) || len < sizeof(*h) || len > MAX_TABLE_LEN) {
		pr_warn("acpidump: bad table at %#llx\n", pa);
		memunmap(h);
		return NULL;
	}
	memunmap(h);

	p = memremap(pa, len, MEMREMAP_WB);
	if (!p)
		return NULL;
	b = &blobs[nblobs];
	b->data = kvmalloc(len, GFP_KERNEL);
	if (!b->data) {
		memunmap(p);
		return NULL;
	}
	memcpy(b->data, p, len);
	memunmap(p);
	b->size = len;
	h = b->data;

	for (i = 0; i < nblobs; i++)
		if (!memcmp(((struct hdr *)blobs[i].data)->sig, h->sig, 4))
			n++;
	if (n)
		snprintf(name, sizeof(name), "%.4s-%d", h->sig, n);
	else
		snprintf(name, sizeof(name), "%.4s", h->sig);
	debugfs_create_blob(name, 0400, dir, b);
	pr_info("acpidump: %s at %#llx, %u bytes, OEM %.6s %.8s\n",
		name, pa, len, h->oem, h->oem_table);
	nblobs++;
	return h;
}

static int __init acpidump_init(void)
{
	const struct hdr *xsdt, *t;
	u8 *r;
	u64 xsdt_pa, pa;
	u32 i, n;

	r = memremap(rsdp, 36, MEMREMAP_WB);
	if (!r)
		return -ENOMEM;
	if (memcmp(r, "RSD PTR ", 8) || r[15] < 2) {
		pr_err("acpidump: no ACPI 2.0 RSDP at %#lx\n", rsdp);
		memunmap(r);
		return -ENODEV;
	}
	memcpy(&xsdt_pa, r + 24, 8);
	memunmap(r);

	dir = debugfs_create_dir("acpidump", NULL);
	xsdt = grab(xsdt_pa);
	if (!xsdt || memcmp(xsdt->sig, "XSDT", 4)) {
		pr_err("acpidump: no XSDT at %#llx\n", xsdt_pa);
		debugfs_remove_recursive(dir);
		return -ENODEV;
	}
	n = (xsdt->len - sizeof(*xsdt)) / 8;
	for (i = 0; i < n; i++) {
		memcpy(&pa, (const u8 *)xsdt + sizeof(*xsdt) + 8 * i, 8);
		t = grab(pa);
		/* The DSDT is not in the XSDT: the FADT points at it. */
		if (t && !memcmp(t->sig, "FACP", 4)) {
			u64 dsdt = 0;
			u32 dsdt32;

			if (t->len >= 148)
				memcpy(&dsdt, (const u8 *)t + 140, 8);
			if (!dsdt && t->len >= 44) {
				memcpy(&dsdt32, (const u8 *)t + 40, 4);
				dsdt = dsdt32;
			}
			grab(dsdt);
		}
	}
	pr_info("acpidump: %d tables in /sys/kernel/debug/acpidump\n", nblobs);
	return 0;
}

static void __exit acpidump_exit(void)
{
	int i;

	debugfs_remove_recursive(dir);
	for (i = 0; i < nblobs; i++)
		kvfree(blobs[i].data);
}

module_init(acpidump_init);
module_exit(acpidump_exit);
MODULE_DESCRIPTION("Copy firmware ACPI tables to debugfs on an acpi=off system");
MODULE_LICENSE("GPL");
