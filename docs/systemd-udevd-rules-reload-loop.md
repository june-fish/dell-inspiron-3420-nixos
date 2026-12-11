# systemd-udevd re-parses all udev rules on every event-loop pass when rules.d is a symlink

Found 2026-10-16 on NixOS (systemd 260.5, nixpkgs 7c8764b) on a Dell Inspiron
14 3420; most likely affects every NixOS system running systemd ≥ 260, and any
distribution where a rules directory is reached through a symlink.

## Symptom

`systemd-udevd` sits at 50-90 % of one core on an idle system (87 % here,
measured with `/proc/<pid>/stat`), with only ~0.4 device events per second.
`strace` shows it opening every `*.rules` file (~110 here), dlopen'ing
`libnss_systemd.so.2` and talking to `/run/systemd/userdb/*` about once a
second. With `udevadm control --log-level debug` the journal shows

    Udev rules need reloading
    Reading rules file: /etc/udev/rules.d/00-path.rules
    ...

repeating although no rules file changed. `udevadm monitor` shows nothing
unusual; `inotify` on the rules directories is silent. A freshly restarted
udevd behaves the same.

Measured cost on this machine (8-core sc8180x): the whole system idled at
110 % of one core (udevd plus the upowerd/nsncd it drags along); 8 % after the
workaround below.

## Cause

`src/udev/udev-rules.c`:

```c
int udev_rules_load(UdevRules **ret_rules, ResolveNameTiming resolve_name_timing, char * const *extra) {
        ...
        r = conf_files_list_strv_full(".rules", /* root= */ NULL, CONF_FILES_REGULAR | CONF_FILES_FILTER_MASKED,
                                      (const char* const*) directories, &files, &n_files);
        FOREACH_ARRAY(i, files, n_files)
                udev_rules_parse_file(rules, c, ...);   /* -> hashmap_put_stats_by_path(&rules->stats_by_path, c->original_path, &c->st) */
}

bool udev_rules_should_reload(UdevRules *rules) {
        ...
        r = config_get_stats_by_path(".rules", NULL, 0, RULES_DIRS, /* check_dropins= */ false, &stats_by_path);
        if (!stats_by_path_equal(rules->stats_by_path, stats_by_path)) {
                log_debug("Udev rules need reloading");
                return true;
        }
}
```

The loader keys its map by `ConfFile.original_path`, i.e. the path under the
rules directory as listed (`/etc/udev/rules.d/00-path.rules`).
`config_get_stats_by_path()` (src/shared/conf-parser.c) keys its map by the
strings `conf_files_list_strv()` returns, which here are the **resolved**
paths (`/nix/store/<hash>-udev-rules/00-path.rules`; visible as the paths
udevd `stat()`s in the trace). `stats_by_path_equal()` looks every key of one
map up in the other, so the two maps never compare equal whenever a rules
directory (or a rules file) is a symlink, and `udev_rules_should_reload()`
returns true on every call, i.e. whenever the event loop checks
(`manager.c`, before each event dispatch / periodically).

On NixOS `/etc/udev/rules.d` is a symlink (`/etc/udev/rules.d ->
/etc/static/udev/rules.d -> /nix/store/...-udev-rules`), so the condition
holds permanently. Masked (empty) files are not the cause:
`config_get_stats_by_path()` skips `null_or_empty` files too, and making the
one empty file non-empty changed nothing.

## Fix

Key both maps by the same path form. Either make `udev_rules_load()` record
`c->resolved_path`, or make `udev_rules_should_reload()` build its map from
`conf_files_list_strv_full()` with the same flags and `ConfFile.original_path`
(so masked/non-regular handling matches as well).

## Workaround (NixOS)

Make the rules directory a real directory so both path forms coincide
(`modules/dell-inspiron-14-3420/power.nix`):

```nix
system.activationScripts.udev-rules-realdir = lib.stringAfter [ "etc" ] ''
  if [ -d /etc/static/udev/rules.d ]; then
    rm -rf /etc/udev/rules.d
    mkdir -p /etc/udev/rules.d
    cp -L /etc/static/udev/rules.d/* /etc/udev/rules.d/
  fi
'';
```

`setup-etc.pl` only warns ("directory contains user files. Symlinking may
fail.") on later activations and leaves the directory alone. Result: udevd
from 49 % user + 37 % sys to 8 % + 9 %, no more "need reloading" lines, events
still processed (`udevadm trigger` + `udevadm settle` fine).

## How to check a machine

```
top -p "$(pgrep -x systemd-udevd)"          # idle udevd should be ~0 %
udevadm control --log-level debug; sleep 5; udevadm control --log-level info
journalctl -u systemd-udevd --since -8s -o cat | grep -c 'need reloading'   # should be 0
```
