#!/bin/bash
# Full hardware regression: KV4P-HT on USB serial + HackRF. Usage: ./run_all.sh [ble|usb] (default: both)
# Transmits briefly on 145.4125 MHz (2 m FM simplex, low power). Needs the venv from README.md.
cd "$(dirname "$0")"
PY=${PY:-../../.scratchpad/venv/bin/python}
for tr in ${1:-ble usb}; do
  echo "================ transport: $tr"
  echo "-- voice RX (HackRF tone -> radio -> Opus -> host)"
  $PY voice_rx_test.py --transport $tr --txvga 20 --secs 8 2>&1 | grep -E "^frames|^tone"
  echo "-- voice TX levels (limiter)"
  $PY tx_levels.py $tr 1 -30,-24,-12,-1 2>&1 | grep -E "^in"
  echo "-- voice TX start/end preserved"
  $PY tx_edges.py $tr 2>&1 | grep marker
  echo "-- voice TX under delivery jitter"
  $PY tx_jitter.py $tr 2>&1 | grep -E "dropouts"
  echo "-- APRS TX (radio -> HackRF -> direwolf)"
  $PY aprs_tx_test.py $tr 3 2>&1 | grep "decoded by"
  echo "-- APRS RX (HackRF -> radio -> Opus -> direwolf)"
  $PY aprs_rx_test.py $tr 2>&1 | grep "decoded"
done
