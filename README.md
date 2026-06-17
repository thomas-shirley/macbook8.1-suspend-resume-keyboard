# MacBook8,1 suspend/resume fix (keyboard, trackpad & display)

Fix for the **MacBook8,1** (2015 12" Retina MacBook) losing its built-in Apple
SPI **keyboard**, **trackpad**, and the **display** after waking from suspend on
Linux. Confirmed on Ubuntu, kernel 6.17.0-35-generic.

## Symptom

After a normal (deep-S3) suspend/resume the laptop wakes but:

- the built-in keyboard and trackpad are dead, and
- the screen often stays black,

and the kernel log floods with `applespi` SPI transfer errors until you force a
hard power-off. External USB input still works; the *built-in* SPI devices do
not.

## Root cause

The internal keyboard/trackpad hang off an Intel **SPI controller** (PCI
`0000:00:15.4`, driver `pxa2xx_spi_pci`) that uses a **legacy INTx interrupt**
(pin C → **IRQ 21**), not MSI. The `applespi` driver relies on that completion
interrupt to know when each SPI transfer finishes.

On a **deep-S3** resume the controller loses power and the ACPI interrupt link
for IRQ 21 is **not restored**. The completion IRQ never fires again, so *every*
SPI transfer times out with `-110` (`-ETIMEDOUT`). The result is a dead keyboard
plus a log storm that only a hard reboot clears.

This matches the known upstream `applespi` GPE-on-resume bug
(`cb22/macbook12-spi-driver` PR #30, omarchy issue #1954, *"IRQ 21 never
increments"*). The in-tree GPE fix on kernel 6.17 still fails on this machine.

## The fix: suspend-to-idle (s2idle)

Switch the system's default sleep state from **deep-S3** to **s2idle**
(suspend-to-idle). s2idle keeps the SPI controller **powered**, so IRQ 21 keeps
firing across the suspend and nothing has to be re-initialised — which is why
this single change recovers the keyboard, trackpad **and** display at once.

It's applied by adding one kernel command-line parameter:

```
mem_sleep_default=s2idle
```

**Trade-off:** s2idle draws more battery during sleep than deep-S3, because the
machine stays in a low-power idle rather than a true S3 suspend. This was the
accepted compromise — a working laptop beats a slightly longer standby time.

## Files

| File | Purpose |
|------|---------|
| `install-s2idle.sh` | Makes the fix permanent. Run once as root, then reboot. |
| `test-s2idle.sh` | Non-permanent test: proves s2idle fixes it before you commit to it. |

### `install-s2idle.sh`

Run as root, then reboot:

```sh
sudo sh install-s2idle.sh
sudo reboot
```

What it does (all idempotent):

1. Removes an obsolete `/usr/lib/systemd/system-sleep/applespi-resume-fix.sh`
   sleep-hook if present (an earlier dead-end approach — see below).
2. Backs up `/etc/default/grub` (timestamped `.bak`) and inserts
   `mem_sleep_default=s2idle` into `GRUB_CMDLINE_LINUX_DEFAULT`, skipping if it's
   already there.
3. Runs `update-grub` (or `grub-mkconfig`).

**Verify after reboot:**

```sh
cat /sys/power/mem_sleep      # expect: [s2idle] deep
```

The brackets show the active default. Then close the lid, reopen, and confirm
the keyboard/trackpad/display come back.

### `test-s2idle.sh`

A safe, **non-permanent** check. Run as root, ideally over SSH:

```sh
sudo sh test-s2idle.sh
```

It records the IRQ 21 count, flips `mem_sleep` to s2idle for **one self-waking
30-second suspend** (`rtcwake`), then restores the previous mode. It reports a
**PASS** when, after resume:

- IRQ 21 incremented (the completion interrupt is still firing),
- there are zero `-110` / timeout lines in the kernel log, and
- the Apple SPI Keyboard input device is still present.

On FAIL it unloads `applespi` to stop the log flood. It changes nothing
permanently — use `install-s2idle.sh` once you've seen it pass.

## Verification (this machine, 2026-06-17)

A real lid-close suspend after a permanent install:

```
PM: suspend entry (s2idle)
IRQ 21: 39767 → 49865   (+10098 across the cycle)
applespi -110 / timeout lines: 0
keyboard, trackpad, display: all restored
```

## Dead end (do not revisit)

Rebinding the `applespi` child device **or** the parent GSPI PCI controller does
**not** work — a live rebind with no suspend reproduces the exact `-110` storm
and forces a hard reboot. The old sleep-hook that did this
(`applespi-resume-fix.sh`) made resume *worse*, which is why `install-s2idle.sh`
deletes it. s2idle is the correct fix.
