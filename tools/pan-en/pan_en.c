// SPDX-License-Identifier: GPL-2.0-only
/* Test: (re)send the pmic_glink USBC "ALTMODE_PAN_EN" request (enable
 * per-port alt-mode notifications) from a separate client, without
 * reloading pmic_glink_altmode. Load once; it cannot be unloaded (pmic_glink
 * clients cannot be unregistered). Resend with:
 *   echo 1 > /sys/module/pan_en/parameters/kick
 */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/soc/qcom/pmic_glink.h>

#define USBC_CMD_WRITE_REQ	0x15
#define ALTMODE_PAN_EN		0x10

struct usbc_write_req {
	struct pmic_glink_hdr hdr;
	__le32 cmd;
	__le32 arg;
	__le32 reserved;
};

static struct pmic_glink_client *client;

static void pan_en_cb(const void *data, size_t len, void *priv)
{
	const struct pmic_glink_hdr *h = data;

	if (len >= sizeof(*h))
		pr_info("pan_en: rx owner=%u type=%u opcode=%#x len=%zu\n",
			le32_to_cpu(h->owner), le32_to_cpu(h->type),
			le32_to_cpu(h->opcode), len);
}

static void pan_en_pdr(void *priv, int state)
{
	pr_info("pan_en: pdr state %d\n", state);
}

static int pan_en_send(void)
{
	struct usbc_write_req req = {};

	req.hdr.owner = cpu_to_le32(PMIC_GLINK_OWNER_USBC);
	req.hdr.type = cpu_to_le32(PMIC_GLINK_REQ_RESP);
	req.hdr.opcode = cpu_to_le32(USBC_CMD_WRITE_REQ);
	req.cmd = cpu_to_le32(ALTMODE_PAN_EN);
	return pmic_glink_send(client, &req, sizeof(req));
}

static int kick_set(const char *val, const struct kernel_param *kp)
{
	int ret = client ? pan_en_send() : -ENODEV;

	pr_info("pan_en: PAN_EN sent: %d\n", ret);
	return ret;
}
static const struct kernel_param_ops kick_ops = { .set = kick_set };
module_param_cb(kick, &kick_ops, NULL, 0200);

static int __init pan_en_init(void)
{
	struct device *dev;
	int ret;

	struct device *pg, *child;

	/* devm_pmic_glink_client_alloc() wants a child of the pmic_glink
	 * device (it takes pmic_glink from dev->parent): use one of its
	 * auxiliary devices (altmode/ucsi/battmgr). */
	pg = bus_find_device_by_name(&platform_bus_type, NULL, "pmic-glink");
	if (!pg)
		return -ENODEV;
	child = device_find_any_child(pg);
	put_device(pg);
	if (!child)
		return -ENODEV;
	dev = child;
	client = devm_pmic_glink_client_alloc(dev, PMIC_GLINK_OWNER_USBC, pan_en_cb, pan_en_pdr, NULL);
	put_device(child);
	if (IS_ERR(client))
		return PTR_ERR(client);
	pmic_glink_client_register(client);
	ret = pan_en_send();
	pr_info("pan_en: PAN_EN sent at load: %d\n", ret);
	__module_get(THIS_MODULE);	/* never unload: the client stays registered */
	return 0;
}
module_init(pan_en_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("resend pmic_glink altmode PAN_EN (test)");
