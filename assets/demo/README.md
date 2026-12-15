# Reelo offline media sample

reelo-synthetic.mp4 is a 45-second H.264 test clip generated on 2026-12-12 from FFmpeg's testsrc2 synthetic pattern. It contains no third-party footage, still images, music, voices, or other source media. The generated asset is included for Reelo development and demonstration, and Reelo may redistribute it with the application.

The clip is shared by the nine offline demo episodes. Episode IDs remain distinct in the catalog. MEDIA-LICENSE.json records each ID, the packaged path, redistribution statement, and SHA-256 digest.

The media can be regenerated with FFmpeg using the following command.

    ffmpeg -y -f lavfi -i 'testsrc2=size=640x360:rate=24' -t 00:00:45 -an -c:v libx264 -profile:v baseline -level 3.0 -pix_fmt yuv420p -crf 34 -preset veryfast -movflags +faststart assets/demo/reelo-synthetic.mp4
