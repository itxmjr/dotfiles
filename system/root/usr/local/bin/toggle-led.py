#!/usr/bin/env python3
import glob
from evdev import InputDevice, ecodes

for path in glob.glob('/dev/input/by-id/*CASUE*event-kbd'):
    dev = InputDevice(path)
    is_on = ecodes.LED_SCROLLL in dev.leds()
    dev.set_led(ecodes.LED_SCROLLL, 0 if is_on else 1)
