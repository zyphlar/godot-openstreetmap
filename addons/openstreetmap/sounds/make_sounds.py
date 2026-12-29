#!/usr/bin/env python3
"""Synthesizes the looping train sounds next to this script. Needs numpy and make_sounds.py of the vehicle demo, and only has to run again after a change here."""
import importlib.util
from pathlib import Path

import numpy as np

FOLDER = Path(__file__).parent
spec = importlib.util.spec_from_file_location("car_sounds", FOLDER.parents[2]/"openstreetmap_demos"/"car"/"sounds"/"make_sounds.py")
car = importlib.util.module_from_spec(spec)
spec.loader.exec_module(car)

# Lengths of the axle distances and the rail in meters, at a speed of 15 meters per second
JOINT = 24.0
AXLES = [0.0, 1.8, 6.5, 8.3]
SPEED = 15.0
# The notes of an American locomotive horn in hertz
HORN = [311.1, 370.0, 415.3, 493.9, 622.3]


def wheels(joints):
    """Steel rumbles on steel, and every joint of the rail clacks below each axle."""
    count = round(joints*JOINT/SPEED*car.RATE)
    t = np.arange(count)/car.RATE
    clacks = np.zeros(count)
    ring = np.exp(-t*45)*(np.sin(2*np.pi*95*t)+0.6*np.sin(2*np.pi*230*t)+0.25*np.sin(2*np.pi*720*t))*(1-np.exp(-t/0.002))
    for joint in range(joints):
        for axle in AXLES:
            clacks[round((joint*JOINT+axle)/SPEED*car.RATE) % count] += car.rng.uniform(0.8, 1.0)
    clacks = np.fft.irfft(np.fft.rfft(clacks)*np.fft.rfft(ring), count)
    rumble = car.shaped_noise(count, lambda f: (f > 25)/(1+(f/180)**2))
    return car.soften(rumble+2.2*clacks/np.abs(clacks).max())


def horn(seconds):
    """Five trumpets blow a chord, and whole numbers of waves make it loop."""
    count = round(seconds*car.RATE)
    t = np.arange(count)/car.RATE
    result = np.zeros(count)
    for note in HORN:
        note = round(note*seconds)/seconds
        for harmonic in range(1, 9):
            result += np.sin(2*np.pi*note*harmonic*t+car.rng.uniform(0, 6))/harmonic**1.1
    return np.tanh(0.25*result)+0.03*car.shaped_noise(count, lambda f: (f > 300)/(1+(f/2500)**2))


if __name__ == "__main__":
    car.save(FOLDER/"train_engine.wav", car.engine(620, 14, 0.35))
    car.save(FOLDER/"train_wheels.wav", wheels(4))
    car.save(FOLDER/"train_horn.wav", horn(2.0))
