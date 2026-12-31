#!/usr/bin/env python3
"""Synthesizes the looping aircraft sounds of the vehicle demo. Needs numpy, and only has to run again after a change here."""
from pathlib import Path

import numpy as np

from make_car_sounds import RATE, engine, save, shaped_noise, soften

FOLDER = Path(__file__).parents[1]/"openstreetmap_demos"/"aircraft"/"sounds"

BLADES_PER_SECOND = 11


def rotor(seconds):
    """Every blade pushes a soft thump of air down, and the turbine hums below it."""
    count = round(seconds*RATE)
    t = np.arange(count)/RATE
    place = (t*BLADES_PER_SECOND) % 1.0
    thump = np.exp(-place*7.0)*(1-np.exp(-place*60.0))
    air = shaped_noise(count, lambda f: (f > 20)/(1+(f/230)**2))
    body = np.sin(2*np.pi*4*BLADES_PER_SECOND*t)+0.5*np.sin(2*np.pi*7*BLADES_PER_SECOND*t)
    hum = np.sin(2*np.pi*140*t)+0.4*np.sin(2*np.pi*281*t)
    return soften(thump*(0.8*air+0.9*body)+0.12*air+0.06*hum)


def turbine(seconds):
    """Air roars out of a jet engine, and its fan whines above that."""
    count = round(seconds*RATE)
    t = np.arange(count)/RATE
    roar = shaped_noise(count, lambda f: (f > 25)/(1+(f/260)**1.6))
    hiss = shaped_noise(count, lambda f: np.exp(-((f-1500)/900)**2))
    # Whole numbers of waves fit into the loop
    whine = sum(level*np.sin(2*np.pi*round(tone*seconds)/seconds*t+0.4*np.sin(2*np.pi*round(3*seconds)/seconds*t)) for tone, level in [(620, 1.0), (935, 0.5), (1240, 0.35)])
    return soften(roar+0.5*hiss+0.4*whine)


if __name__ == "__main__":
    save(FOLDER/"rotor.wav", rotor(3.0))
    save(FOLDER/"propeller.wav", engine(1500, 32, 0.6)+0.35*shaped_noise(round(32*120/1500*RATE), lambda f: (f > 60)/(1+(f/300)**2)))
    # New sounds belong at the end, because the random numbers of the others would change
    save(FOLDER/"jet.wav", turbine(3.0))
