`colors.avif` and `colors-10bit.avif` are synthetic 4 × 2 RGB images generated for this project.
The source PPM has two red, two green, two blue, then two white pixels.
They were encoded with FFmpeg and libaom-av1 using `-still-picture 1 -crf 0
-cpu-used 8` and `-pix_fmt yuv444p` / `yuv444p10le` respectively. The test fixture is released under the
repository's Apache-2.0 license.
