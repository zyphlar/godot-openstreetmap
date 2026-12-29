#!/usr/bin/env python3
"""Synthesizes the looping car sounds of the vehicle demo. Needs numpy, and only has to run again after a change here. Import the files without compression, because it clicks at every loop."""
import struct
from pathlib import Path

import numpy as np

RATE = 22050
FOLDER = Path(__file__).parents[1]/"openstreetmap_demos"/"car"/"sounds"
rng = np.random.default_rng(4)


def shaped_noise(count, gain):
    """Returns noise that loops, with the gain for every frequency."""
    spectrum = np.fft.rfft(rng.standard_normal(count))
    noise = np.fft.irfft(spectrum*gain(np.fft.rfftfreq(count, 1/RATE)), count)
    return noise/np.std(noise)


def soften(samples):
    """Leaves a fifth of everything above the low hum, and a larger number here makes the car sound smaller and sharper."""
    return np.fft.irfft(np.fft.rfft(samples)*(0.2+0.8/(1+(np.fft.rfftfreq(len(samples), 1/RATE)/260)**4)), len(samples))


def engine(rpm, cycles, brightness):
    """A four-cylinder engine fires four times in two turns, and every shot rings through the exhaust."""
    count = round(cycles*120/rpm*RATE)
    shots = np.zeros(count)
    strength = [1.0, 0.86, 0.95, 0.8]
    for shot in range(4*cycles):
        place = (shot+0.02*rng.standard_normal())/(4*cycles)*count
        base = int(place)
        force = strength[shot % 4]*(1+0.06*rng.standard_normal())
        shots[base % count] += force*(1-place+base)
        shots[(base+1) % count] += force*(place-base)
    t = np.arange(count)/RATE
    ring = np.zeros(count)
    for frequency, decay, level in [(62, 24, 0.7), (118, 32, 0.7), (205, 48, 0.6), (390, 75, 0.6*brightness), (610, 100, 0.5*brightness), (980, 150, 0.35*brightness), (1650, 240, 0.18*brightness)]:
        ring += level*np.exp(-decay*t)*np.sin(2*np.pi*frequency*t)
    ring *= 1-np.exp(-t/0.0012)
    exhaust = np.fft.irfft(np.fft.rfft(shots-shots.mean())*np.fft.rfft(ring), count)
    exhaust /= np.std(exhaust)
    # Intake noise breathes with the shots
    envelope = np.fft.irfft(np.fft.rfft(shots)*np.fft.rfft(np.exp(-t/0.006)), count)
    intake = shaped_noise(count, lambda f: 1/(1+(f/900)**2)*(f/(f+150)))*envelope/envelope.max()
    return soften(np.tanh(0.7*(exhaust+0.3*brightness*intake)))


def road(seconds):
    """Tires rumble low and wind hisses above them."""
    count = round(seconds*RATE)
    tires = shaped_noise(count, lambda f: np.exp(-((f-160)/190)**2)*(f > 25))
    wind = shaped_noise(count, lambda f: (f > 120)/(1+(f/800)**1.8))
    return soften(0.6*tires+0.55*wind)


def save(name, samples):
    # Browsers fade in at the start and need samples after the end, and playing never comes back to either
    count = len(samples)
    # The loop starts where the wave is flat, because browsers shift the end by a sample or two
    steps = np.abs(np.diff(samples))
    lead = min(range(RATE//10, RATE//2), key=lambda i: steps[i-6:i+6].max())
    samples = np.concatenate([samples, samples[:lead+RATE//20]])
    data = (samples/np.abs(samples).max()*0.9*32767).astype("<i2").tobytes()
    loop = struct.pack("<9I6I", 0, 0, 1000000000//RATE, 60, 0, 0, 0, 1, 0, 0, 0, lead, lead+count, 0, 0)
    chunks = b"fmt "+struct.pack("<IHHIIHH", 16, 1, 1, RATE, 2*RATE, 2, 16)+b"data"+struct.pack("<I", len(data))+data+b"smpl"+struct.pack("<I", len(loop))+loop
    Path(name).write_bytes(b"RIFF"+struct.pack("<I", 4+len(chunks))+b"WAVE"+chunks)


if __name__ == "__main__":
    save(FOLDER/"engine_low.wav", engine(1000, 22, 0.8))
    save(FOLDER/"engine_high.wav", engine(2200, 44, 0.8))
    save(FOLDER/"road.wav", road(4.0))
