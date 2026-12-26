# sensor_timeline

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## sensor_timeline (document): Sensor values over time for app sensor_replay and physical sensor_replay
Limits: size: 16 MB
Rule: offsetMs never goes back, and pcmS16LE and imageData hold what their names say
  version: whole number 1 to 1; required
  events: list of object, 1 to 100000 items; required
    offsetMs: whole number 0 to 86400000; From the start, never less than the event before it; required
    motion: object
      steps: whole number at least 0, or null; Step count as the app expects it, total or increment
      accelerationG: object, or null
        x: number; required
        y: number; required
        z: number; required
      rotationRate: object, or null; Three components in the unit the receiving app expects
        x: number; required
        y: number; required
        z: number; required
      At least one of: steps, accelerationG, rotationRate
    workout: object
      heartRateBPM: number at least 0, or null
      distanceMeters: number at least 0, or null; Total or increment as the app expects it
      activeEnergyKcal: number at least 0, or null; Total or increment as the app expects it
      cadenceSPM: number at least 0, or null
      phase: one of running, paused, ended, or null
      At least one of: heartRateBPM, distanceMeters, activeEnergyKcal, cadenceSPM, phase
    location: object
      latitude: number -90 to 90; required
      longitude: number -180 to 180; required
      horizontalAccuracyMeters: number at least 0, or null
      verticalAccuracyMeters: number at least 0, or null
      speedMPS: number at least 0, or null
      altitudeMeters: number, or null
      courseDegrees: number 0 to 360, not 360, or null
    microphone: object
      sampleRate: whole number 8000 to 192000; required
      pcmS16LE: text; One channel of 16-bit PCM in base64; required
    camera: object
      imageData: text; A PNG or JPEG in base64, up to 8192 pixels on each side and 16 megapixels; required
    Exactly one of: motion, or workout, or location, or microphone, or camera
Example: {"version":1,"events":[{"offsetMs":0,"workout":{"heartRateBPM":92}},{"offsetMs":1000,"motion":{"steps":2}}]}
