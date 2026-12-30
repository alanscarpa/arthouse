# Wall Test

A small test app that puts a print on a plain wall in six different ways and shows how far off each one is. It is separate from ArtHouse and has only a debug build, so it can't be sent to the App Store by accident.

**Compiles and opens on an iPhone 16 Pro** (Xcode 27.2, 2026-12-30), with no fixes needed. The wall maths was checked in Python on made-up walls. The wall test below hasn't been done yet.

`WallPlacement.swift` is the part to keep. It needs only ARKit and simd, so it can be copied into the app as it is. The rest is the test screen.

| Method | What you do | Phones |
|---|---|---|
| Laser | Aim at the wall, tap | Pro only |
| Floor line | Line up the green line with the bottom of the wall, tap | All |
| Phone edge | Hold the phone flat, push its top edge against the wall, tap, step back | All |
| Known length | Aim at both ends of something you know the length of | All |
| 3 feet | Stand 3 feet away, tap | All |
| Apple's wall | Aim at the wall, tap. ARKit's own wall finding, for comparison | All |

"Act like a non-Pro iPhone" turns off the laser readings this app uses. ARKit has no public switch that keeps the laser out of its own tracking, so the real proof needs an iPhone without "Pro" in its name.

## On the Mac

1. `git fetch && git switch blank-wall-test`
2. Open `BlankWallTest/BlankWallTest.xcodeproj` in Xcode 26 or later.
3. Under Signing & Capabilities pick the team.
4. Fix what the compiler finds. Raise `CURRENT_PROJECT_VERSION` on each build, so the number at the top of the screen shows which one is running.
5. Run it on the iPhone and allow the camera.
6. Commit fixes to this branch.

## The wall test, about five minutes

You need a tape measure and a plain wall whose bottom edge you can see. Make two small pencil crosses on the wall, 36 inches apart, side by side at chest height.

After every "place", press **Check marks**, aim at one cross, tap, aim at the other, tap. The app shows how much too big or small a print looks.

1. Stand 6 feet away. **Laser**: place, check marks.
2. Turn on **Act like a non-Pro iPhone**. Point at the floor for a moment.
3. **Floor line** from 6 feet: place, check marks. **Start over**, then do it once more.
4. **Floor line** from 10 feet: place, check marks.
5. **Phone edge**: place, step back to 6 feet, check marks.
6. **3 feet**: stand where you think 3 feet is, place, check marks.
7. Press **Runs**, then share. The file has every number.

If you have time: **Apple's wall** from 6 feet, and one **Save distance** with the tape stretched from the wall to the back of the phone, to check the marks against a second measurement.

Aiming at the crosses is itself good to about 1% from 6 feet, so don't read anything into smaller differences.

## Logs

Runs and a plain log stay on the phone until you share them. No pictures and nothing personal. The app has no server, no account and no network calls, so there is no Firebase in it. The full logging standard applies to the real app.
