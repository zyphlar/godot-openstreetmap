#!/usr/bin/env python3
"""Synthesizes the looping aircraft sounds next to this script. Needs numpy, and only has to run again after a change here."""
import sys
from pathlib import Path

import numpy as np

FOLDER = Path(__file__).parent
sys.path.insert(0, str(FOLDER.parent.parent/"car"/"sounds"))
from make_sounds import RATE, engine, save, shaped_noise, soften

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


if __name__ == "__main__":
    save(FOLDER/"rotor.wav", rotor(3.0))
    save(FOLDER/"propeller.wav", engine(1500, 32, 0.6)+0.35*shaped_noise(round(32*120/1500*RATE), lambda f: (f > 60)/(1+(f/300)**2)))
