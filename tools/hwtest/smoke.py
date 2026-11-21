import sys, time
from kv4p import BleRadio
r = BleRadio()
r.connect()
time.sleep(1.0)
r.config(high=False)
t0 = time.time()
while r.version is None and time.time() - t0 < 25:
    time.sleep(0.1)
print("version:", r.version, "after", round(time.time() - t0, 1), "s")
r.close()
