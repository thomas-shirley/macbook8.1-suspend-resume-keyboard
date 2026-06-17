#!/bin/sh
# test-s2idle.sh — verify the s2idle hypothesis for the MacBook8,1 applespi
# suspend bug, SAFELY (self-waking, non-flooding). RUN AS ROOT, ideally over SSH.
#
# Diagnosis recap: the GSPI controller's completion IRQ (legacy INTx, pin C ->
# IRQ 21) stops firing after a deep-S3 resume, so every SPI transfer times out
# (-110) and the kernel log floods until a hard reboot. s2idle keeps the
# controller powered, so IRQ 21 should keep firing and the keyboard should live.
#
# This does NOT change anything permanently: it flips mem_sleep to s2idle for one
# self-waking suspend (rtcwake, 30s), then restores the previous mode.
set -u

IRQ=21
SLEEP_SECS=30

cur=$(cat /sys/power/mem_sleep)            # e.g. "s2idle [deep]"
prev=$(echo "$cur" | sed -n 's/.*\[\(.*\)\].*/\1/p')
echo "mem_sleep before: $cur  (will restore '$prev' after)"

before=$(awk -v i="$IRQ:" '$1==i {for(c=2;c<=NF;c++)s+=$c} END{print s+0}' /proc/interrupts)
echo "IRQ $IRQ count before suspend: $before"

echo "Switching mem_sleep -> s2idle"
echo s2idle > /sys/power/mem_sleep || { echo "FAILED to set s2idle"; exit 1; }

echo "Suspending via rtcwake for ${SLEEP_SECS}s (self-wake)..."
rtcwake -m mem -s "$SLEEP_SECS"
echo "...resumed."

# Give applespi a moment to do (or fail) post-resume transfers.
sleep 5

after=$(awk -v i="$IRQ:" '$1==i {for(c=2;c<=NF;c++)s+=$c} END{print s+0}' /proc/interrupts)
errs=$(journalctl -k --since "1 minute ago" 2>/dev/null | grep -c -- "-110\|SPI transfer timed out")
kbd=$(grep -c "Apple SPI Keyboard" /proc/bus/input/devices)

echo "----------------------------------------"
echo "IRQ $IRQ count after resume: $after  (delta=$((after - before)))"
echo "applespi -110 / timeout lines in last 1 min: $errs"
echo "Apple SPI Keyboard input device present: $([ "$kbd" -gt 0 ] && echo yes || echo NO)"
echo "----------------------------------------"
if [ "$after" -gt "$before" ] && [ "$errs" -eq 0 ] && [ "$kbd" -gt 0 ]; then
    echo "VERDICT: PASS — IRQ firing, no timeout storm, keyboard present."
    echo "To make permanent: add  mem_sleep_default=s2idle  to the kernel cmdline."
else
    echo "VERDICT: FAIL — s2idle did not fix it. Silencing applespi to avoid flood:"
    modprobe -r applespi 2>/dev/null && echo "  applespi unloaded (storm stopped)."
fi

echo "Restoring mem_sleep -> $prev"
echo "$prev" > /sys/power/mem_sleep
