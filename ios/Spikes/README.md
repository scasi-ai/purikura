# Pirikura spikes

Measurement app for step 3 of the consolidated purikura spec: the risky parts, measured on real phones before
any product code. It is not shipped. Bundle IDs `com.mediaglyphics.pirikura.spikes(.uitests)` keep it apart from
the TestFlight app.

Single-phone suite (`SpikeSuite`), run automatically on launch:

1. Live cut-out: front camera 1280×720 at 30 fps, Vision person segmentation on every frame (fast, then
   balanced), frames dropped while busy, and the TrueDepth depth rate.
2. Host compositing: six cut-outs scaled, colour-matched, ordered in two rows and grounded on one floor line
   over a theme background, 1080×1920, Core Image on Metal.
3. Stream encoding: colour and matte packed side by side (720×640), H.264 and HEVC with low-latency rate control.
4. Metal glass fallback: blurred, refracted backdrop with tint and a specular rim, next to real Liquid Glass.

Multi-phone spikes (preview latency, shutter sync, stroke latency, voice latency and echo, colour matching
between models) need the signalling service and more phones.

Make the project on a Mac (xcodeproj gem), then run the UI test on a device:

```bash
cd ios/Spikes && ruby make_project.rb
```

```bash
xcodebuild test -project PirikuraSpikes.xcodeproj -scheme PirikuraSpikes -destination id=<UDID> -allowProvisioningUpdates
```
