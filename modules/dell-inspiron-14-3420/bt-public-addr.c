// SPDX-License-Identifier: GPL-2.0-only
/* bt-public-addr hciN AA:BB:CC:DD:EE:FF
 *
 * Give a Bluetooth controller that came up "unconfigured" (no valid address
 * in its NVM) a public address, over the kernel's management socket. Waits
 * up to 20 s for the controller to finish its setup. Does nothing if the
 * controller already has an address. (btmgmt can do this too, but it is an
 * interactive shell underneath and hangs without a terminal.)
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <poll.h>
#include <sys/socket.h>

#define BTPROTO_HCI		1
#define HCI_DEV_NONE		0xffff
#define HCI_CHANNEL_CONTROL	3

#define MGMT_OP_READ_CONFIG_INFO	0x0037
#define MGMT_OP_SET_PUBLIC_ADDRESS	0x0039
#define MGMT_EV_CMD_COMPLETE		0x0001
#define MGMT_EV_CMD_STATUS		0x0002
#define MGMT_OPTION_PUBLIC_ADDRESS	0x00000002

struct sockaddr_hci {
	sa_family_t hci_family;
	unsigned short hci_dev;
	unsigned short hci_channel;
};

static uint16_t get16(const uint8_t *p) { return p[0] | p[1] << 8; }
static uint32_t get32(const uint8_t *p) { return get16(p) | (uint32_t)get16(p + 2) << 16; }

/* Send one command; return its status (or -1), reply parameters in rsp. */
static int mgmt(int fd, uint16_t op, uint16_t index, const void *param, uint16_t len,
		uint8_t *rsp, size_t rsp_size, size_t *rsp_len)
{
	uint8_t buf[512];
	struct pollfd pfd = { .fd = fd, .events = POLLIN };

	buf[0] = op; buf[1] = op >> 8;
	buf[2] = index; buf[3] = index >> 8;
	buf[4] = len; buf[5] = len >> 8;
	if (len)
		memcpy(buf + 6, param, len);
	if (write(fd, buf, 6 + len) != 6 + len)
		return -1;

	while (poll(&pfd, 1, 5000) > 0) {
		ssize_t n = read(fd, buf, sizeof(buf));
		uint16_t ev, plen;

		if (n < 6)
			return -1;
		ev = get16(buf);
		plen = get16(buf + 4);
		if (n < 6 + plen || plen < 3 || get16(buf + 6) != op)
			continue;	/* some other event */
		if (ev == MGMT_EV_CMD_STATUS)
			return buf[8];
		if (ev == MGMT_EV_CMD_COMPLETE) {
			size_t l = plen - 3;

			if (l > rsp_size)
				l = rsp_size;
			memcpy(rsp, buf + 9, l);
			*rsp_len = l;
			return buf[8];
		}
	}
	return -1;
}

int main(int argc, char **argv)
{
	struct sockaddr_hci sa = { AF_BLUETOOTH, HCI_DEV_NONE, HCI_CHANNEL_CONTROL };
	unsigned int index, a[6];
	uint8_t addr[6], rsp[64];
	size_t rlen;
	int fd, i, st;

	if (argc != 3 || sscanf(argv[1], "hci%u", &index) != 1 ||
	    sscanf(argv[2], "%x:%x:%x:%x:%x:%x", &a[5], &a[4], &a[3], &a[2], &a[1], &a[0]) != 6) {
		fprintf(stderr, "usage: %s hciN AA:BB:CC:DD:EE:FF\n", argv[0]);
		return 2;
	}
	for (i = 0; i < 6; i++)
		addr[i] = a[i];

	fd = socket(AF_BLUETOOTH, SOCK_RAW | SOCK_CLOEXEC, BTPROTO_HCI);
	if (fd < 0 || bind(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
		perror("management socket");
		return 1;
	}

	for (i = 0; i < 40; i++, usleep(500000)) {
		rlen = 0;
		st = mgmt(fd, MGMT_OP_READ_CONFIG_INFO, index, NULL, 0, rsp, sizeof(rsp), &rlen);
		if (st != 0 || rlen < 10)
			continue;	/* not registered yet: still setting up */
		if (!(get32(rsp + 6) & MGMT_OPTION_PUBLIC_ADDRESS)) {
			printf("hci%u already has an address\n", index);
			return 0;
		}
		st = mgmt(fd, MGMT_OP_SET_PUBLIC_ADDRESS, index, addr, 6, rsp, sizeof(rsp), &rlen);
		if (st == 0) {
			printf("hci%u: public address set to %s\n", index, argv[2]);
			return 0;
		}
		fprintf(stderr, "hci%u: setting the address failed (status %d)\n", index, st);
		return 1;
	}
	fprintf(stderr, "hci%u never finished its setup\n", index);
	return 1;
}
