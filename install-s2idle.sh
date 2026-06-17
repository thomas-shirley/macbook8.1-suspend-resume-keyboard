#!/bin/sh
# install-s2idle.sh — make the verified fix permanent.
#
# The MacBook8,1 applespi keyboard/trackpad (and the display) die on deep-S3
# resume because the GSPI controller's IRQ 21 link is not restored. Suspend-to-
# idle (s2idle) keeps the controller powered, so everything survives. This adds
# `mem_sleep_default=s2idle` to the kernel cmdline. RUN AS ROOT. Reboot after.
set -eu

GRUB=/etc/default/grub
PARAM=mem_sleep_default=s2idle

[ "$(id -u)" = 0 ] || { echo "Run as root: sudo sh $0"; exit 1; }

# Remove the old rebind sleep-hook: it runs on s2idle resume too, and a
# controller rebind is exactly what triggers the -110 storm. It must go.
OLD_HOOK=/usr/lib/systemd/system-sleep/applespi-resume-fix.sh
if [ -e "$OLD_HOOK" ]; then
    rm -f "$OLD_HOOK"
    echo "Removed obsolete rebind hook $OLD_HOOK (it would break s2idle resume)."
fi

if grep -q "$PARAM" "$GRUB"; then
    echo "$PARAM already present in $GRUB — nothing to do."
else
    cp -a "$GRUB" "$GRUB.bak.$(date +%Y%m%d-%H%M%S)"
    echo "Backed up $GRUB"
    # Insert the param inside the existing GRUB_CMDLINE_LINUX_DEFAULT="...".
    sed -i "s/^\(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*\)\"/\1 $PARAM\"/" "$GRUB"
    echo "New line:"; grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB"
fi

echo "Updating GRUB..."
if command -v update-grub >/dev/null 2>&1; then
    update-grub
else
    grub-mkconfig -o /boot/grub/grub.cfg
fi
echo "Done. Reboot, then verify with:  cat /sys/power/mem_sleep   (expect: [s2idle] deep)"
